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
import GanglineSequential
import Testing

private enum TransposeFailure: Error, Equatable, Sendable {
    case rejected
}

@Suite("Transpose")
struct TransposeTests {
    @Test func pullPermutesAxesAndPreservesFailure() throws {
        let source = Pull<3, TransposeFailure, Int>(shape: Shape(2, 3, 4)) {
            (index: Index<3>) throws(TransposeFailure) -> Int in
            guard index[0] != 1 || index[1] != 2 || index[2] != 3 else {
                throw .rejected
            }
            return index[0] * 100 + index[1] * 10 + index[2]
        }
        let result = source.transposed(axes: [2, 0, 1])

        #expect(result.shape == Shape(4, 2, 3))
        #expect(try result.produce(at: Index([2, 1, 0])) == 102)
        #expect(throws: TransposeFailure.rejected) {
            try result.produce(at: Index([3, 1, 2]))
        }
    }

    @Test func matrixMemberAndFreeFormsTransposeSources() {
        let matrix = Pull(shape: Shape(2, 3)) {
            $0[0] * 10 + $0[1]
        }

        #expect(matrix.transposed().shape == Shape(3, 2))
        #expect(Array(matrix.transposed(), using: .sequential()) == [0, 10, 1, 11, 2, 12])
        #expect(Array(transpose(matrix), using: .sequential()) == [0, 10, 1, 11, 2, 12])
        #expect(
            Array(transpose(matrix, axes: [1, 0]), using: .sequential())
                == [0, 10, 1, 11, 2, 12]
        )
    }

    @Test func rankThreeViewsShareTheUnderlyingAxisConvention() {
        let shape = Shape(2, 3, 4)
        let source = Pull(shape: shape) { $0[0] * 100 + $0[1] * 10 + $0[2] }
        let view = source.transposed(axes: [2, 0, 1])

        #expect(view.shape == Shape(4, 2, 3))
        var expectedView: [Int] = []
        for k in 0 ..< 4 {
            for i in 0 ..< 2 {
                for j in 0 ..< 3 {
                    expectedView.append(i * 100 + j * 10 + k)
                }
            }
        }
        #expect(Array(view, using: .sequential()) == expectedView)

        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
        buffer.initialize(repeating: -1)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }
        let sink = Push(shape: shape, into: buffer).transposed(axes: [2, 0, 1])
        #expect(sink.shape == view.shape)
        sink.drain(from: view, using: .sequential())

        #expect(Array(buffer) == [
            0, 1, 2, 3, 10, 11, 12, 13, 20, 21, 22, 23,
            100, 101, 102, 103, 110, 111, 112, 113, 120, 121, 122, 123,
        ])
    }

    @Test(arguments: [
        [0, 1, 2], [0, 2, 1], [1, 0, 2],
        [1, 2, 0], [2, 0, 1], [2, 1, 0],
    ])
    func rankThreeInverseRoundTripsRestoreBothViews(permutation: [Int]) {
        let axes = InlineArray<3, Int> { permutation[$0] }
        let inverse = InlineArray<3, Int> { permutation.firstIndex(of: $0)! }
        let shape = Shape(2, 3, 4)
        let source = Pull(shape: shape) { $0[0] * 100 + $0[1] * 10 + $0[2] }
        let restored = source.transposed(axes: axes).transposed(axes: inverse)
        let expected = [
            0, 1, 2, 3, 10, 11, 12, 13, 20, 21, 22, 23,
            100, 101, 102, 103, 110, 111, 112, 113, 120, 121, 122, 123,
        ]

        #expect(restored.shape == shape)
        #expect(Array(restored, using: .sequential()) == expected)

        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
        buffer.initialize(repeating: -1)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }
        let sink = Push(shape: shape, into: buffer)
            .transposed(axes: axes).transposed(axes: inverse)
        #expect(sink.shape == shape)
        sink.drain(from: source, using: .sequential())
        #expect(Array(buffer) == expected)
    }

    @Test func memberAndFreeFormsTransposeSinks() {
        let memberBuffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 6)
        let freeBuffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 6)
        memberBuffer.initialize(repeating: 0)
        freeBuffer.initialize(repeating: 0)
        defer {
            memberBuffer.deinitialize()
            memberBuffer.deallocate()
            freeBuffer.deinitialize()
            freeBuffer.deallocate()
        }

        let member = Push(shape: Shape(2, 3), into: memberBuffer).transposed()
        let free = transpose(
            Push(shape: Shape(2, 3), into: freeBuffer),
            axes: [1, 0]
        )
        let source = Pull(shape: Shape(3, 2)) {
            $0[0] * 10 + $0[1]
        }
        member.drain(from: source, using: .sequential())
        free.drain(from: source, using: .sequential())

        #expect(Array(memberBuffer) == [0, 10, 20, 1, 11, 21])
        #expect(Array(freeBuffer) == [0, 10, 20, 1, 11, 21])
    }

    @Test func scalarTransposeUsesTheEmptyPermutation() {
        let scalar = Pull(shape: Shape()) { _ in 42 }
        let result = scalar.transposed(axes: [])

        #expect(result.shape == Shape())
        #expect(result.produce(at: Index([])) == 42)
    }

    @Test func axesMustFormAPermutation() async {
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape(2, 3)) { _ in 0 }
            _ = source.transposed(axes: [0, 2])
        }
        await #expect(processExitsWith: .failure) {
            let sink = Push<3, Never, Int>(shape: Shape(2, 3, 4)) { _, _ in }
            _ = sink.transposed(axes: [0, 0, 2])
        }
    }
}
