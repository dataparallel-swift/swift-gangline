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
import Testing

private enum PrimitiveFailure: Error, Equatable {
    case rejected(Int)
}

@Suite("Core composition primitives")
struct CorePrimitiveTests {
    @Test func pullProduceIsAvailableThroughGangline() throws {
        let source = Pull<1, PrimitiveFailure, Int>(shape: Shape(2)) {
            (ix: Index<1>) throws(PrimitiveFailure) -> Int in
            if ix[0] == 1 {
                throw .rejected(ix[0])
            }
            return 42
        }

        #expect(try source.produce(at: Index([0])) == 42)
        #expect(throws: PrimitiveFailure.rejected(1)) {
            try source.produce(at: Index([1]))
        }
    }

    @Test func pushConsumeIsAvailableThroughGangline() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let sink = Push(into: buffer)
        sink.consume(42, at: Index([1]))

        #expect(Array(buffer) == [0, 42])
    }
}
