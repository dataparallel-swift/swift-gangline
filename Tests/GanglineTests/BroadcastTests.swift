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

private enum BroadcastFailure: Error, Equatable, Sendable {
    case rejected
}

@Suite("Broadcast")
struct BroadcastTests {
    @Test func expandsSingletonAxes() async {
        let source = Pull(shape: Shape<2>([2, 1])) {
            $0[0] * 10
        }
        let result = source.broadcast(to: Shape([2, 3]))

        #expect(result.shape == Shape<2>([2, 3]))
        #expect(await Array(result, using: Seq.self) == [0, 0, 0, 10, 10, 10])
    }

    @Test func addsLeadingAxes() async {
        let vector = Pull(from: [10, 20, 30])
        let result: Pull<2, Never, Int> = vector.broadcast(to: Shape([2, 3]))

        #expect(await Array(result, using: Seq.self) == [10, 20, 30, 10, 20, 30])
    }

    @Test func reshapeThenBroadcastInsertsAnArbitraryAxis() async {
        let column = Pull(from: [10, 20, 30]).reshape(to: Shape([3, 1]))
        let result = column.broadcast(to: Shape([3, 2]))

        #expect(await Array(result, using: Seq.self) == [10, 10, 20, 20, 30, 30])
    }

    @Test func broadcastsScalarsAndEmptyResults() async {
        let scalar = Pull(shape: Shape<0>([])) { _ in 7 }
        let matrix: Pull<2, Never, Int> = scalar.broadcast(to: Shape([2, 2]))
        let empty = Pull(from: [42]).broadcast(to: Shape([0]))

        #expect(await Array(matrix, using: Seq.self) == [7, 7, 7, 7])
        #expect(await Array(empty, using: Seq.self).isEmpty)
    }

    @Test func preservesTypedFailures() {
        let source = Pull<1, BroadcastFailure, Int>(shape: Shape([1])) {
            _ throws(BroadcastFailure) in throw .rejected
        }
        let result: Pull<2, BroadcastFailure, Int> =
            source.broadcast(to: Shape([2, 3]))

        #expect(throws: BroadcastFailure.rejected) {
            try result.produce(at: [1, 2])
        }
    }

    @Test func validatesRankAndAlignedExtents() async {
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape<2>([2, 3])) { _ in 0 }
            let _: Pull<1, Never, Int> = source.broadcast(to: Shape([3]))
        }
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape<2>([2, 2])) { _ in 0 }
            _ = source.broadcast(to: Shape([2, 3]))
        }
    }
}
