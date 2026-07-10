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
        let source = Pull<3, TransposeFailure, Int>(shape: Shape([2, 3, 4])) {
            (index: Index<3>) throws(TransposeFailure) -> Int in
            guard index[0] != 1 || index[1] != 2 || index[2] != 3 else {
                throw .rejected
            }
            return index[0] * 100 + index[1] * 10 + index[2]
        }
        let result = source.transposed(axes: [2, 0, 1])

        #expect(result.shape == Shape<3>([4, 2, 3]))
        #expect(try result.produce(at: [2, 1, 0]) == 102)
        #expect(throws: TransposeFailure.rejected) {
            try result.produce(at: [3, 1, 2])
        }
    }

    @Test func matrixMemberAndFreeFormsTransposeSources() async {
        let matrix = Pull(shape: Shape<2>([2, 3])) {
            $0[0] * 10 + $0[1]
        }

        #expect(matrix.transposed().shape == Shape<2>([3, 2]))
        #expect(await Array(matrix.transposed(), using: Seq.self) == [0, 10, 1, 11, 2, 12])
        #expect(await Array(transpose(matrix), using: Seq.self) == [0, 10, 1, 11, 2, 12])
        #expect(
            await Array(transpose(matrix, axes: [1, 0]), using: Seq.self)
                == [0, 10, 1, 11, 2, 12]
        )
    }

    @Test func memberAndFreeFormsTransposeSinks() async {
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

        let member = Push(shape: Shape<2>([2, 3]), into: memberBuffer).transposed()
        let free = transpose(
            Push(shape: Shape<2>([2, 3]), into: freeBuffer),
            axes: [1, 0]
        )
        let source = Pull(shape: Shape<2>([3, 2])) {
            $0[0] * 10 + $0[1]
        }
        await member.drain(from: source, using: Seq.self)
        await free.drain(from: source, using: Seq.self)

        #expect(Array(memberBuffer) == [0, 10, 20, 1, 11, 21])
        #expect(Array(freeBuffer) == [0, 10, 20, 1, 11, 21])
    }

    @Test func scalarTransposeUsesTheEmptyPermutation() {
        let scalar = Pull(shape: Shape<0>([])) { _ in 42 }
        let result = scalar.transposed(axes: [])

        #expect(result.shape == Shape<0>([]))
        #expect(result.produce(at: []) == 42)
    }

    @Test func axesMustFormAPermutation() async {
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape<2>([2, 3])) { _ in 0 }
            _ = source.transposed(axes: [0, 2])
        }
        await #expect(processExitsWith: .failure) {
            let sink = Push<3, Never, Int>(shape: Shape([2, 3, 4])) { _, _ in }
            _ = sink.transposed(axes: [0, 0, 2])
        }
    }
}
