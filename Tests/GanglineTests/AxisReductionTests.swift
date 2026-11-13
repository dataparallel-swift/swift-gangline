// Copyright (c) 2026 The Gangline project authors.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Gangline
import GanglineMulticore
import GanglineSequential
import Synchronization
import Testing

private enum AxisFailure: Error, Equatable {
    case source
    case combining
}

@Suite("Axis reduction")
struct AxisReductionTests {
    @Test func infersScalarAndDefaultsToLastAxis() {
        let scalar = Pull(from: [1, 2, 3]).reduce(10, -)
        #expect(scalar.shape == Shape())
        #expect(scalar.produce(at: Index()) == 4)

        let matrix = Pull(shape: Shape(2, 3)) { $0[0] * 10 + $0[1] }
        let vector = matrix.reduce(7, +)
        #expect(vector.shape == Shape(2))
        #expect(Array(vector, using: .sequential()) == [10, 40])

        let volume = Pull(shape: Shape(2, 3, 4)) { $0[0] * 100 + $0[1] * 10 + $0[2] }
        let plane = volume.reduce(5, +)
        #expect(plane.shape == Shape(2, 3))
        #expect(Array(plane, using: .sequential()) == [11, 51, 91, 411, 451, 491])
    }

    @Test(arguments: [
        [2, 3, 4], [1, 2, 3], [2, 1, 3], [2, 3, 1],
        [0, 2, 3], [2, 0, 3], [2, 3, 0], [0, 0, 0],
    ], 0 ..< 3)
    func removesEachAxisInOrder(extents: [Int], axis: Int) async {
        let source = Pull(shape: Shape(extents[0], extents[1], extents[2])) { $0[0] * 100 + $0[1] * 10 + $0[2] }
        // A string accumulator makes order, grouping and distinct result type observable.
        let folded = source.reduce(along: axis, "s") { "\($0)|\($1)" }
        let remaining = extents.enumerated().filter { $0.offset != axis }.map(\.element)
        #expect(folded.shape.extent == Index([remaining[0], remaining[1]]))
        var expected: [String] = []
        for first in 0 ..< remaining[0] {
            for second in 0 ..< remaining[1] {
                var coordinates = [first, second]
                coordinates.insert(0, at: axis)
                var result = "s"
                for coordinate in 0 ..< extents[axis] {
                    coordinates[axis] = coordinate
                    result += "|\(coordinates[0] * 100 + coordinates[1] * 10 + coordinates[2])"
                }
                expected.append(result)
            }
        }
        #expect(Array(folded, using: .sequential()) == expected)
        #expect(await Array(folded, using: .parallel()) == expected)
    }

    @Test func genericRanksAndDefaultAxis() {
        func fold<let InputRank: Int, let OutputRank: Int>(
            _ source: Pull<InputRank, Never, Int>
        ) -> Pull<OutputRank, Never, Int> {
            source.reduce(3, +)
        }
        let source = Pull<4, Never, Int>(shape: Shape([2, 3, 4, 5])) { index in
            let outer = index[0] * 1000 + index[1] * 100
            return outer + index[2] * 10 + index[3]
        }
        let last: Pull<3, Never, Int> = fold(source)
        #expect(last.shape == Shape(2, 3, 4))
        #expect(last.produce(at: Index(1, 2, 3)) == 6163)
        let middle: Pull<3, Never, Int> = source.reduce(along: 1, 3, +)
        #expect(middle.shape == Shape(2, 4, 5))
        #expect(middle.produce(at: Index(1, 2, 3)) == 3372)
    }

    @Test func emptyAxesNeverEvaluateSourceOrCombiner() throws {
        let source = Pull<3, AxisFailure, Int>(shape: Shape(2, 0, 3)) {
            _ throws(AxisFailure) in throw .source
        }
        let folded = source.reduce(along: 1, 17) {
            _, _ throws(AxisFailure) in throw .combining
        }
        #expect(try Array(folded, using: .sequential()) == Array(repeating: 17, count: 6))
        let retained = source.reduce(along: 2, 17, +)
        #expect(retained.shape == Shape(2, 0))
        #expect(try Array(retained, using: .sequential()).isEmpty)
        #expect(Pull(from: [Int]()).reduce(42, +).produce(at: Index()) == 42)
    }

    @Test func isLazyAndRecomputesOnEachProduction() {
        let calls = Atomic(0)
        let combinations = Atomic(0)
        let source = Pull(shape: Shape(2, 3)) { index in
            calls.wrappingAdd(1, ordering: .relaxed)
            return index[0] * 10 + index[1]
        }
        let folded = source.reduce(0) { result, element in
            combinations.wrappingAdd(1, ordering: .relaxed)
            return result + element
        }
        #expect(calls.load(ordering: .relaxed) == 0)
        #expect(combinations.load(ordering: .relaxed) == 0)
        #expect(folded.produce(at: Index(1)) == 33)
        #expect(folded.produce(at: Index(1)) == 33)
        #expect(calls.load(ordering: .relaxed) == 6)
        #expect(combinations.load(ordering: .relaxed) == 6)
    }

    @Test func composesWithTranspositionMappingAndRouting() {
        let matrix = Pull(shape: Shape(2, 3)) { $0[0] * 10 + $0[1] }
        let result = matrix.transposed().reduce(0, +).map { Double($0) / 2 }.reversed(along: 0)
        #expect(Array(result, using: .sequential()) == [7, 6, 5])
        let twice = matrix.reduce(0, +).reduce(0, +)
        #expect(twice.produce(at: Index()) == 36)
    }

    @Test func propagatesFirstTypedFailureAndStopsThatFold() async {
        let calls = Atomic(0)
        let source = Pull<1, AxisFailure, Int>(shape: Shape(4)) { index throws(AxisFailure) in
            calls.wrappingAdd(1, ordering: .relaxed)
            if index[0] == 2 {
                throw .source
            }
            return index[0]
        }
        let sourceFailure = source.reduce(0, +)
        #expect(throws: AxisFailure.source) { try sourceFailure.produce(at: Index()) }
        #expect(calls.load(ordering: .relaxed) == 3)
        let combiningFailure = source.reduce(0) { result, element throws(AxisFailure) in
            if element == 1 {
                throw .combining
            }
            return result + element
        }
        #expect(throws: AxisFailure.combining) { try combiningFailure.produce(at: Index()) }
        #expect(calls.load(ordering: .relaxed) == 5)
        await #expect(throws: AxisFailure.combining) {
            try await Array(combiningFailure, using: .parallel())
        }
    }

    @Test func rejectsInvalidAxesAndRanksAtConstruction() async {
        await #expect(processExitsWith: .failure) {
            _ = fill(shape: Shape(2, 3), repeating: 1).reduce(along: -1, 0, +)
        }
        await #expect(processExitsWith: .failure) {
            _ = fill(shape: Shape(2, 3), repeating: 1).reduce(along: 2, 0, +)
        }
        await #expect(processExitsWith: .failure) {
            let _: Pull<2, Never, Int> = fill(shape: Shape([2, 3, 4, 5]), repeating: 1).reduce(0, +)
        }
        await #expect(processExitsWith: .failure) {
            let _: Pull<0, Never, Int> = fill(shape: Shape(), repeating: 1).reduce(0, +)
        }
    }
}
