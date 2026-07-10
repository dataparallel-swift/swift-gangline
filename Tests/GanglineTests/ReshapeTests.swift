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

private enum ReshapeFailure: Error, Equatable, Sendable {
    case rejected(Int)
}

@Suite("Reshape")
struct ReshapeTests {
    @Test func pullReshapeChangesRankAndExtentsInRowMajorOrder() async {
        let source = Pull(shape: Shape<2>([2, 3])) { index in
            index[0] * 10 + index[1]
        }
        let reshaped = source.reshape(to: Shape<3>([3, 1, 2]))

        #expect(reshaped.shape == Shape<3>([3, 1, 2]))
        #expect(await Array(reshaped, using: Seq.self) == [0, 1, 2, 10, 11, 12])
    }

    @Test func pushReshapeChangesRankAndExtentsInRowMajorOrder() async {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 6)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let destination = Push(shape: Shape<2>([2, 3]), into: buffer)
        let sink = destination.reshape(to: Shape<3>([3, 1, 2]))
        let source = Pull(shape: sink.shape) { index in
            sink.shape.linearize(index) + 1
        }
        await sink.drain(from: source, using: Seq.self)

        #expect(sink.shape == Shape<3>([3, 1, 2]))
        #expect(Array(buffer) == [1, 2, 3, 4, 5, 6])
    }

    @Test func flattenReturnsRankOnePullAndPushViews() async {
        let source = Pull(shape: Shape<2>([2, 2])) { index in
            index[0] * 2 + index[1] + 1
        }
        let flattenedSource = source.flatten()

        #expect(flattenedSource.shape == Shape<1>([4]))
        #expect(await Array(flattenedSource, using: Seq.self) == [1, 2, 3, 4])

        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let destination = Push(shape: Shape<2>([2, 2]), into: buffer)
        let flattenedSink = destination.flatten()
        #expect(flattenedSink.shape == Shape<1>([4]))
        await flattenedSink.drain(from: Pull(from: [5, 6, 7, 8]), using: Seq.self)
        #expect(Array(buffer) == [5, 6, 7, 8])
    }

    @Test func reshapeSupportsScalarAndEmptyShapes() async {
        let scalar = Pull(shape: Shape<0>([]), repeating: 42)
            .reshape(to: Shape<2>([1, 1]))
        let empty = Pull(shape: Shape<2>([2, 0]), repeating: 42)
            .reshape(to: Shape<3>([0, 3, 4]))

        #expect(await Array(scalar, using: Seq.self) == [42])
        #expect(await Array(empty, using: Seq.self).isEmpty)
    }

    @Test func reshapePreservesPullAndPushFailures() {
        let source = Pull<2, ReshapeFailure, Int>(shape: Shape([2, 2])) {
            (index: Index<2>) throws(ReshapeFailure) -> Int in
            if index[0] == 1 && index[1] == 0 {
                throw .rejected(2)
            }
            return 0
        }
        let reshapedSource = source.reshape(to: Shape<1>([4]))

        #expect(throws: ReshapeFailure.rejected(2)) {
            try reshapedSource.produce(at: [2])
        }

        let destination = Push<2, ReshapeFailure, Int>(shape: Shape([2, 2])) {
            (index: Index<2>, _: Int) throws(ReshapeFailure) in
            if index[0] == 1 && index[1] == 0 {
                throw .rejected(2)
            }
        }
        let reshapedSink = destination.reshape(to: Shape<1>([4]))

        #expect(throws: ReshapeFailure.rejected(2)) {
            try reshapedSink.consume(0, at: [2])
        }
    }

    @Test func reshapeRequiresEqualElementCounts() async {
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape<2>([2, 3])) { _ in 0 }
            _ = source.reshape(to: Shape<1>([5]))
        }
        await #expect(processExitsWith: .failure) {
            let destination = Push<2, Never, Int>(shape: Shape([2, 3])) { _, _ in }
            _ = destination.reshape(to: Shape<1>([5]))
        }
    }
}
