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

private enum SegmentFailure: Error, Equatable {
    case metadata
    case source
    case combining
}

@Suite("Segmented reduction")
struct SegmentedReductionTests {
    @Test func factoriesInferFailuresAndPreserveRank() throws {
        let source = Pull(from: [1, 2, 3, 4, 5])
        let offsets = Segments.offsets(Pull(from: [0, 2, 2, 5]))
        let ranges = Segments.ranges(Pull(from: [3 ..< 5, 0 ..< 2, 1 ..< 4]))
        #expect(Array(offsets.ranges, using: .sequential()) == [0 ..< 2, 2 ..< 2, 2 ..< 5])
        #expect(Array(source.reduce(segments: offsets, 10, -), using: .sequential()) == [7, 10, -2])
        #expect(Array(source.reduce(segments: ranges, 0, +), using: .sequential()) == [9, 3, 9])
        let matrix = source.reshape(to: Shape(1, 5))
        let result = matrix.reduce(segments: .offsets(Pull(from: [1, 3, 5])), 0, +)
        #expect(result.shape == Shape(1, 2))
        #expect(Array(result, using: .sequential()) == [5, 9])

        let fallible = source.setFailureType(to: SegmentFailure.self)
        let typed = fallible.reduce(segments: .ranges(Pull(from: [0 ..< 2])), 0, +)
        let _: Pull<1, SegmentFailure, Int> = typed
        #expect(try typed.produce(at: Index(0)) == 3)
        let explicit = Segments<SegmentFailure>.offsets(Pull(from: [0, 2]))
        #expect(try explicit.ranges.produce(at: Index(0)) == 0 ..< 2)
    }

    @Test(arguments: [
        [2, 3, 4], [1, 2, 3], [2, 1, 3], [2, 3, 1],
        [0, 2, 3], [2, 0, 3], [2, 3, 0],
    ], 0 ..< 3)
    func sharedSegmentsAlongEveryAxis(extents: [Int], axis: Int) async {
        let length = extents[axis]
        // Include skew, overlap, partial coverage, reordered ranges and empties.
        let ranges = [length / 2 ..< length, 0 ..< length, 0 ..< 0, 0 ..< min(length, 1)]
        let source = Pull(shape: Shape(extents[0], extents[1], extents[2])) {
            $0[0] * 100 + $0[1] * 10 + $0[2]
        }
        let result = source.reduce(along: axis, segments: .ranges(Pull(from: ranges)), "s") { "\($0)|\($1)" }
        var outputExtents = extents
        outputExtents[axis] = ranges.count
        #expect(result.shape == Shape(outputExtents[0], outputExtents[1], outputExtents[2]))
        var expected: [String] = []
        for i in 0 ..< outputExtents[0] {
            for j in 0 ..< outputExtents[1] {
                for k in 0 ..< outputExtents[2] {
                    var coordinate = [i, j, k]
                    var folded = "s"
                    for position in ranges[coordinate[axis]] {
                        coordinate[axis] = position
                        folded += "|\(coordinate[0] * 100 + coordinate[1] * 10 + coordinate[2])"
                    }
                    expected.append(folded)
                }
            }
        }
        #expect(Array(result, using: .sequential()) == expected)
        #expect(await Array(result, using: .parallel()) == expected)
    }

    @Test func higherRanksAndRoutingCompose() {
        let source = Pull<4, Never, Int>(shape: Shape([2, 3, 4, 5])) {
            $0[0] * 1000 + $0[1] * 100 + $0[2] * 10 + $0[3]
        }
        let result = source.reduce(along: 1, segments: .ranges(Pull(from: [1 ..< 3])), 7, +)
        #expect(result.shape == Shape([2, 1, 4, 5]))
        #expect(result.produce(at: Index([1, 0, 2, 3])) == 2353)

        let matrix = Pull(shape: Shape(2, 3)) { $0[0] * 10 + $0[1] }
        let routed = matrix.transposed().reduce(segments: .offsets(Pull(from: [0, 1, 2])), 0, +)
            .map { $0 * 2 }.reversed(along: 0)
        #expect(Array(routed, using: .sequential()) == [4, 24, 2, 22, 0, 20])
    }

    @Test func emptySegmentsAndEmptyOutputDoNoElementWork() throws {
        let source = Pull<2, SegmentFailure, Int>(shape: Shape(2, 0)) {
            _ throws(SegmentFailure) in throw .source
        }
        let result = source.reduce(segments: .offsets(Pull(from: [0, 0, 0])), 17) {
            _, _ throws(SegmentFailure) in throw .combining
        }
        #expect(result.shape == Shape(2, 2))
        #expect(try Array(result, using: .sequential()) == [17, 17, 17, 17])
        let metadata = Pull<1, SegmentFailure, Range<Int>>(shape: Shape(0)) {
            _ throws(SegmentFailure) in throw .metadata
        }
        let empty = source.reduce(segments: .ranges(metadata), 17, +)
        #expect(empty.shape == Shape(2, 0))
        #expect(try Array(empty, using: .sequential()).isEmpty)
        #expect(Segments.offsets(Pull(from: [0])).ranges.shape == Shape(0))
        #expect(Segments.ranges(Pull(from: [Range<Int>]())).ranges.shape == Shape(0))
    }

    @Test func isLazyAndProducesMetadataOncePerOutput() {
        let reads = Atomic(0)
        let elements = Atomic(0)
        let combinations = Atomic(0)
        let offsets = Pull(shape: Shape(3)) { index in
            reads.wrappingAdd(1, ordering: .relaxed)
            return index[0] * 2
        }
        let source = Pull(shape: Shape(2, 4)) { index in
            elements.wrappingAdd(1, ordering: .relaxed)
            return index[0] * 10 + index[1]
        }
        let result = source.reduce(segments: .offsets(offsets), 0) { total, value in
            combinations.wrappingAdd(1, ordering: .relaxed)
            return total + value
        }
        #expect(reads.load(ordering: .relaxed) == 0)
        #expect(elements.load(ordering: .relaxed) == 0)
        #expect(result.produce(at: Index(1, 1)) == 25)
        #expect(result.produce(at: Index(1, 1)) == 25)
        #expect(reads.load(ordering: .relaxed) == 4)
        #expect(elements.load(ordering: .relaxed) == 4)
        #expect(combinations.load(ordering: .relaxed) == 4)
    }

    @Test func snapshotsCollectionValuesButBorrowsBufferContents() {
        var boundaries = [0, 2]
        let snapshot = Segments.offsets(Pull(from: boundaries))
        boundaries[1] = 3
        #expect(snapshot.ranges.produce(at: Index(0)) == 0 ..< 2)
        boundaries.withUnsafeBufferPointer { buffer in
            let borrowed = Segments.offsets(Pull(from: buffer))
            #expect(borrowed.ranges.produce(at: Index(0)) == 0 ..< 3)
        }

        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
        buffer.initialize(repeating: 0)
        defer { buffer.deinitialize(); buffer.deallocate() }
        buffer[1] = 2
        let descriptor = Segments.offsets(Pull(from: UnsafeBufferPointer(buffer)))
        let source = Pull(from: [1, 2, 3])
        let result = source.reduce(segments: descriptor, 0, +)
        #expect(result.produce(at: Index(0)) == 3)
        // Mutation occurs between completed evaluations, never during one.
        buffer[1] = 3
        #expect(result.produce(at: Index(0)) == 6)
    }

    @Test(arguments: [0, 1])
    func metadataFailureStopsBeforeSource(lowerOrUpper: Int) async {
        let metadataReads = Atomic(0)
        let elementReads = Atomic(0)
        let offsets = Pull<1, SegmentFailure, Int>(shape: Shape(2)) { index throws(SegmentFailure) in
            metadataReads.wrappingAdd(1, ordering: .relaxed)
            if index[0] == lowerOrUpper {
                throw .metadata
            }
            return index[0]
        }
        let source = Pull<1, SegmentFailure, Int>(shape: Shape(1)) { _ in
            elementReads.wrappingAdd(1, ordering: .relaxed)
            return 1
        }
        let result = source.reduce(segments: .offsets(offsets), 0, +)
        #expect(throws: SegmentFailure.metadata) { try result.produce(at: Index(0)) }
        #expect(metadataReads.load(ordering: .relaxed) == lowerOrUpper + 1)
        #expect(elementReads.load(ordering: .relaxed) == 0)
        await #expect(throws: SegmentFailure.metadata) { try await Array(result, using: .parallel()) }
    }

    @Test func sourceAndCombinerFailuresStopInOrder() async {
        let calls = Atomic(0)
        let source = Pull<1, SegmentFailure, Int>(shape: Shape(4)) { index throws(SegmentFailure) in
            calls.wrappingAdd(1, ordering: .relaxed)
            if index[0] == 2 {
                throw .source
            }
            return index[0]
        }
        let descriptor = Segments.ranges(Pull(from: [0 ..< 4]).setFailureType(to: SegmentFailure.self))
        let result = source.reduce(segments: descriptor, 0, +)
        #expect(throws: SegmentFailure.source) { try result.produce(at: Index(0)) }
        #expect(calls.load(ordering: .relaxed) == 3)
        let combining = source.reduce(segments: descriptor, 0) { result, value throws(SegmentFailure) in
            if value == 1 {
                throw .combining
            }
            return result + value
        }
        #expect(throws: SegmentFailure.combining) { try combining.produce(at: Index(0)) }
        #expect(calls.load(ordering: .relaxed) == 5)
        await #expect(throws: SegmentFailure.combining) { try await Array(combining, using: .parallel()) }

        let metadata = Pull<1, SegmentFailure, Range<Int>>(shape: Shape(1)) {
            _ throws(SegmentFailure) in throw .metadata
        }
        let mapped = Segments.ranges(metadata.mapError { _ in SegmentFailure.combining })
        #expect(throws: SegmentFailure.combining) { try mapped.ranges.produce(at: Index(0)) }
    }

    @Test func rejectsStructuralErrorsWithoutInspectingContents() async {
        // Invalid contents are a caller obligation, not a construction-time scan.
        let invalid = Segments.ranges(Pull(from: [-1 ..< 9]))
        _ = fill(shape: Shape(2), repeating: 1).reduce(segments: invalid, 0, +)
        await #expect(processExitsWith: .failure) { _ = Segments.offsets(Pull(from: [Int]())) }
        await #expect(processExitsWith: .failure) {
            _ = fill(shape: Shape(), repeating: 1).reduce(segments: .ranges(Pull(from: [0 ..< 0])), 0, +)
        }
        await #expect(processExitsWith: .failure) {
            _ = fill(shape: Shape(2), repeating: 1).reduce(along: -1, segments: .offsets(Pull(from: [0])), 0, +)
        }
        await #expect(processExitsWith: .failure) {
            _ = fill(shape: Shape(2), repeating: 1).reduce(along: 1, segments: .offsets(Pull(from: [0])), 0, +)
        }
    }
}
