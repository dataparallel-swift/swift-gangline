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

private enum DiscardFailure: Error, Sendable {
    case unused
}

@Suite("Discard")
struct DiscardTests {
    @Test func freeDiscardBuildsANonthrowingSink() async {
        let sink: Push<1, Never, Int> = discard(shape: Shape([3]))
        await sink.drain(from: Pull(from: [1, 2, 3]), using: Seq.self)
    }

    @Test func initializerPreservesAnExplicitFailureType() throws {
        let sink: Push<1, DiscardFailure, Int> =
            Push(shape: Shape([1]), discarding: Int.self)

        try sink.consume(42, at: [0])
    }

    @Test func contrazipCanDiscardOneComponent() async {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let kept = Push(into: buffer)
        let ignored: Push<1, Never, String> =
            discard(shape: kept.shape, as: String.self)
        let sink = contrazip(kept, ignored)
        let source = Pull(shape: sink.shape) {
            ($0[0] + 1, "ignored")
        }
        await sink.drain(from: source, using: Seq.self)

        #expect(Array(buffer) == [1, 2, 3])
    }
}
