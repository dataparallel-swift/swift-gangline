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
import Synchronization
import Testing

private enum ScatterFailure: Error, Equatable, Sendable {
    case rejected(Int)
}

@Suite("Scatter")
struct ScatterTests {
    @Test func routesPermutation() async {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let sink = scatter(into: Push(into: buffer), shape: Shape<1>([4])) { index in
            [3 - index[0]]
        }
        await sink.drain(from: Pull(from: [1, 2, 3, 4]), using: Seq.self)

        #expect(Array(buffer) == [4, 3, 2, 1])
    }

    @Test func changesRank() async {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let destination = Push(shape: Shape<1>([4]), into: buffer)
        let sink = scatter(into: destination, shape: Shape<2>([2, 2])) { index in
            [index[1] * 2 + index[0]]
        }
        let source = Pull(shape: sink.shape) { index in
            index[0] * 10 + index[1]
        }
        await sink.drain(from: source, using: Seq.self)

        #expect(sink.shape == Shape<2>([2, 2]))
        #expect(Array(buffer) == [0, 10, 1, 11])
    }

    @Test func dropsNilRoutesAndRemainsLazy() async {
        let mappings = Mutex(0)
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: -1)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let sink = scatter(into: Push(into: buffer), shape: Shape<1>([4])) { index in
            mappings.withLock { $0 += 1 }
            return index[0].isMultiple(of: 2) ? index : nil
        }

        #expect(mappings.withLock { $0 } == 0)
        await sink.drain(from: Pull(from: [10, 11, 12, 13]), using: Seq.self)
        #expect(mappings.withLock { $0 } == 4)
        #expect(Array(buffer) == [10, -1, 12, -1])
    }

    @Test func indexMappingMayThrowSharedFailure() {
        let destination = Push<1, ScatterFailure, Int>(shape: Shape([3])) { _, _ in }
        let sink = scatter(into: destination, shape: Shape<1>([3])) {
            (index: Index<1>) throws(ScatterFailure) -> Index<1>? in
            if index[0] == 1 {
                throw .rejected(index[0])
            }
            return index
        }

        #expect(throws: ScatterFailure.rejected(1)) {
            try sink.consume(7, at: [1])
        }
    }

    @Test func preservesDestinationFailure() {
        let destination = Push<1, ScatterFailure, Int>(shape: Shape([3])) {
            (index: Index<1>, _: Int) throws(ScatterFailure) in
            if index[0] == 2 {
                throw .rejected(index[0])
            }
        }
        let sink = scatter(into: destination, shape: Shape<1>([3])) {
            (index: Index<1>) throws(ScatterFailure) -> Index<1>? in
            [2 - index[0]]
        }

        #expect(throws: ScatterFailure.rejected(2)) {
            try sink.consume(7, at: [0])
        }
    }
}
