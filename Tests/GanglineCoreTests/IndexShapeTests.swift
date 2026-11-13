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

import GanglineCore
import Testing

@Suite("Index and Shape")
struct IndexShapeTests {
    @Test func wrapperConstructionAndValueSemantics() {
        let inferred = Index([2, 4, 6])
        let positional = Index(2, 4, 6)
        #expect(inferred == positional)
        #expect(Index(2) == Index([2]))
        #expect(inferred.count == 3)
        #expect(Index(2, 4) == Index([2, 4]))
        #expect(Index<3>(repeating: 7) == Index([7, 7, 7]))
        var copy = inferred
        copy[1] = 9
        #expect(copy == Index([2, 9, 6]))
        #expect(inferred[1] == 4)
        #expect(Set([inferred, positional, copy]).count == 2)
        func increment(_ value: inout Int) {
            value += 1
        }
        increment(&copy[0])
        #expect(copy[0] == 3)
        #expect(inferred[0] == 2)
        #expect(inferred.description == "Index<3>([2, 4, 6])")
        #expect(Index([]).description == "Index<0>([])")
        #expect(Shape(inferred) == Shape(2, 4, 6))
    }

    @Test func wrapperRetainsInlineLayout() {
        func check<let Rank: Int>(_: Index<Rank>.Type) {
            #expect(MemoryLayout<Index<Rank>>.size == MemoryLayout<InlineArray<Rank, Int>>.size)
            #expect(MemoryLayout<Index<Rank>>.stride == MemoryLayout<InlineArray<Rank, Int>>.stride)
            #expect(MemoryLayout<Index<Rank>>.alignment == MemoryLayout<InlineArray<Rank, Int>>.alignment)
        }
        check(Index<0>.self)
        check(Index<1>.self)
        check(Index<2>.self)
        check(Index<3>.self)
        check(Index<8>.self)
    }

    @Test func unlabeledShapeConstructorsInferRank() {
        #expect(Shape([]).size == 1)
        #expect(Shape(Index([])).rank == 0)
        #expect(Shape(Index()).rank == 0)
        #expect(Shape(Index(3)).size == 3)
        #expect(Shape(Index(2, 3)) == Shape([2, 3]))
        #expect(Shape(Index(2, 3, 4)) == Shape([2, 3, 4]))
        let extent = Index<8>(repeating: 2)
        #expect(Shape(extent).size == 256)
    }

    @Test func positionalShapeConstructorsInferRankAndPreserveExtents() {
        let scalar = Shape()
        let vector = Shape(7)
        let matrix = Shape(2, 3)
        let volume = Shape(2, 3, 4)

        #expect(scalar == Shape<0>([]))
        #expect(vector == Shape<1>([7]))
        #expect(matrix == Shape<2>([2, 3]))
        #expect(volume == Shape<3>([2, 3, 4]))
        #expect(scalar.size == 1)
        #expect(vector.size == 7)
        #expect(matrix.size == 6)
        #expect(volume.size == 24)
        #expect(Shape(0).size == 0)
        #expect(Shape(0, Int.max).size == 0)
        #expect(Shape(Int.max, Int.max, 0).size == 0)
    }

    @Test func positionalShapeConstructorsValidateExtents() async {
        await #expect(processExitsWith: .failure) { _ = Shape(-1) }
        await #expect(processExitsWith: .failure) { _ = Shape(0, -1) }
        await #expect(processExitsWith: .failure) { _ = Shape(0, 1, -1) }
        await #expect(processExitsWith: .failure) { _ = Shape(Int.max, 2) }
        await #expect(processExitsWith: .failure) { _ = Shape(1, Int.max, 2) }
    }

    @Test func indexGenerationPropagatesTypedFailure() {
        enum Failure: Error, Equatable { case stop }
        #expect(throws: Failure.stop) {
            try Index<3> { axis throws(Failure) in
                if axis == 1 {
                    throw .stop
                }
                return axis
            }
        }
    }

    @Test func indexStoresFixedRankCoordinates() {
        let index: Index<3> = Index([2, 4, 6])
        #expect(index[0] == 2)
        #expect(index[1] == 4)
        #expect(index[2] == 6)

        let generated = Index<3> { dimension in dimension * 10 }
        #expect(generated[0] == 0)
        #expect(generated[1] == 10)
        #expect(generated[2] == 20)
    }

    @Test func rankZeroIndexAndShapeRepresentScalar() {
        let coordinate = Index()
        #expect(coordinate == Index([]))
        #expect(coordinate.count == 0)
        let shape = Shape()
        #expect(shape.rank == 0)
        #expect(shape.size == 1)
        #expect(shape.linearize(Index([])) == 0)
        #expect(shape.linearize(shape.delinearize(0)) == 0)
    }

    @Test func shapeSizeMultipliesExtents() {
        #expect(Shape(7).size == 7)
        #expect(Shape(2, 3).size == 6)
        #expect(Shape(2, 3, 4).size == 24)
    }

    @Test func zeroExtentsAreAllowedAndHaveNoElements() {
        #expect(Shape(0).size == 0)
        #expect(Shape(0, 5).size == 0)
        #expect(Shape(3, 0, 1).size == 0)
        #expect(Shape(Int.max, Int.max, 0).size == 0)
    }

    @Test func containsRecognizesValidCoordinates() {
        let matrix = Shape(2, 3)
        #expect(matrix.contains(Index([0, 0])))
        #expect(matrix.contains(Index([1, 2])))
        #expect(!matrix.contains(Index([-1, 0])))
        #expect(!matrix.contains(Index([0, -1])))
        #expect(!matrix.contains(Index([2, 0])))
        #expect(!matrix.contains(Index([0, 3])))

        #expect(Shape().contains(Index([])))
        #expect(!Shape(2, 0).contains(Index([0, 0])))
    }

    @Test func linearizeUsesRowMajorOrderWithLastDimensionFastest() {
        let matrix = Shape(2, 3)
        #expect(matrix.linearize(Index([0, 0])) == 0)
        #expect(matrix.linearize(Index([0, 1])) == 1)
        #expect(matrix.linearize(Index([0, 2])) == 2)
        #expect(matrix.linearize(Index([1, 0])) == 3)
        #expect(matrix.linearize(Index([1, 1])) == 4)
        #expect(matrix.linearize(Index([1, 2])) == 5)

        let volume = Shape(2, 3, 4)
        #expect(volume.linearize(Index([0, 0, 1])) == 1)
        #expect(volume.linearize(Index([0, 1, 0])) == 4)
        #expect(volume.linearize(Index([1, 0, 0])) == 12)
        #expect(volume.linearize(Index([1, 2, 3])) == 23)
    }

    @Test func delinearizeInvertsLinearize() {
        let shape = Shape(2, 3, 4)

        for linear in 0 ..< shape.size {
            let index = shape.delinearize(linear)
            #expect(shape.linearize(index) == linear)
        }

        let last = shape.delinearize(23)
        #expect(last[0] == 1)
        #expect(last[1] == 2)
        #expect(last[2] == 3)
    }

    @Test func negativeExtentsFailPrecondition() async {
        await #expect(processExitsWith: .failure) {
            _ = Shape<2>([3, -1])
        }
    }

    @Test func overflowingNonEmptySizeFailsPrecondition() async {
        await #expect(processExitsWith: .failure) {
            _ = Shape<2>([Int.max, 2])
        }
    }

    @Test func linearizeRejectsOutOfBoundsIndices() async {
        await #expect(processExitsWith: .failure) {
            _ = Shape(2, 3).linearize(Index([2, 0]))
        }

        await #expect(processExitsWith: .failure) {
            _ = Shape(2, 3).linearize(Index([0, -1]))
        }
    }

    @Test func zeroSizedShapesHaveNoValidIndices() async {
        await #expect(processExitsWith: .failure) {
            _ = Shape(2, 0).linearize(Index([0, 0]))
        }

        await #expect(processExitsWith: .failure) {
            _ = Shape(2, 0).delinearize(0)
        }
    }

    @Test func delinearizeRejectsOutOfBoundsLinearOffsets() async {
        await #expect(processExitsWith: .failure) {
            _ = Shape(2, 3).delinearize(6)
        }

        await #expect(processExitsWith: .failure) {
            _ = Shape(2, 3).delinearize(-1)
        }
    }

    @Test func shapesCompareByExtent() {
        // Independently constructed shapes with equal extents must compare equal.
        // swiftlint:disable:next identical_operands
        #expect(Shape(2, 3) == Shape(2, 3))
        #expect(Shape(2, 3) != Shape(3, 2))
    }

    @Test func shapesHashByExtent() {
        let a = Shape(2, 3)
        let equalToA = Shape(2, 3)
        let b = Shape(3, 2)
        var values = [a: "a", b: "b"]
        values[equalToA] = "updated"

        #expect(values.count == 2)
        #expect(values[a] == "updated")
        #expect(values[b] == "b")
    }

    @Test func shapeDescriptionIsSourceLike() {
        #expect(String(describing: Shape(3, 4)) == "Shape<2>([3, 4])")
        #expect(String(describing: Shape()) == "Shape<0>([])")
        #expect(String(describing: Shape(3, 0)) == "Shape<2>([3, 0])")
    }

    @Test func intersectionIsElementwiseMinimum() {
        let a = Shape(2, 5, 4)
        let b = Shape(3, 4, 10)

        #expect(a.intersection(b) == Shape(2, 4, 4))
    }
}
