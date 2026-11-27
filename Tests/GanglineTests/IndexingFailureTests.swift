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

private enum IndexingFailure: Error, Equatable, Sendable {
    case rejected(Int)
}

@Suite("Indexing typed failures")
struct IndexingFailureTests {
    @Test(arguments: [false, true])
    func composedViewsPreserveBranchFailureAndCoordinates(upper: Bool) {
        let source = Pull<2, IndexingFailure, Int>(shape: Shape(2, 3)) { index throws(IndexingFailure) in
            throw .rejected(index[0] * 10 + index[1])
        }
        let sink = Push<2, IndexingFailure, Int>(shape: source.shape) { index, _ throws(IndexingFailure) in
            throw .rejected(index[0] * 10 + index[1])
        }
        let sources = source.split(along: 1, at: 1)
        let sinks = sink.split(along: 1, at: 1)
        let joinedSource = concat(sources.lower, sources.upper, along: 1)
            .transposed().reversed(along: 0)
        let joinedSink = concat(sinks.lower, sinks.upper, along: 1)
            .transposed().reversed(along: 0)
        // (row, column) in the transformed [3, 2] view maps to
        // (column, 2 - row) in the original [2, 3] domain.
        let coordinate = Index(upper ? 0 : 2, 1)
        let expected = IndexingFailure.rejected(upper ? 12 : 10)
        #expect(throws: expected) { try joinedSource.produce(at: coordinate) }
        #expect(throws: expected) { try joinedSink.consume(0, at: coordinate) }
    }

    @Test func gatherIndexMappingMayThrowSharedFailure() {
        let source = Pull(from: [10, 20, 30])
            .setFailureType(to: IndexingFailure.self)
        let gathered = gather(source, shape: Shape(3)) {
            (index: Index<1>) throws(IndexingFailure) -> Index<1> in
            if index[0] == 1 {
                throw .rejected(index[0])
            }
            return index
        }

        #expect(throws: IndexingFailure.rejected(1)) {
            let _: [Int] = try Array(gathered, using: .sequential())
        }
    }

    @Test(arguments: [false, true])
    func indexedRoutesAreLazyAndPreserveFailureOrder(routeFails: Bool) {
        let events = Mutex<[Int]>([])
        let routes = Pull<1, IndexingFailure, Index<2>>(shape: Shape(3)) { index throws(IndexingFailure) in
            events.withLock { $0.append(index[0]) }
            if routeFails {
                throw .rejected(1)
            }
            return Index(0, 0)
        }
        let source = Pull<2, IndexingFailure, Int>(shape: Shape(1, 1)) { _ throws(IndexingFailure) in
            events.withLock { $0.append(2) }
            throw .rejected(2)
        }
        let destination = Push<2, IndexingFailure, Int>(shape: Shape(1, 1)) { _, _ throws(IndexingFailure) in
            events.withLock { $0.append(3) }
            throw .rejected(3)
        }
        let gathered = gather(source, at: routes)
        let scattered = scatter(into: destination, at: routes)

        #expect(gathered.shape == routes.shape)
        #expect(scattered.shape == routes.shape)
        #expect(events.withLock { $0.isEmpty })

        #expect(throws: IndexingFailure.rejected(routeFails ? 1 : 2)) {
            try gathered.produce(at: Index(0))
        }
        #expect(throws: IndexingFailure.rejected(routeFails ? 1 : 3)) {
            try scattered.consume(4, at: Index(0))
        }
        #expect(events.withLock { $0 } == (routeFails ? [0, 0] : [0, 2, 0, 3]))
    }

    @Test func slicePreservesSourceFailure() {
        let source = Pull<2, IndexingFailure, Int>(shape: Shape(2, 2)) {
            (index: Index<2>) throws(IndexingFailure) -> Int in
            if index[0] == 1 && index[1] == 1 {
                throw .rejected(11)
            }
            return index[0] * 10 + index[1]
        }
        let sliced = source.slice(from: Index([1, 1]), shape: Shape(1, 1))

        #expect(throws: IndexingFailure.rejected(11)) {
            let _: [Int] = try Array(sliced, using: .sequential())
        }
    }

    @Test func shiftedPreservesDestinationFailure() {
        let destination = Push<2, IndexingFailure, Int>(shape: Shape(2, 2)) {
            (index: Index<2>, _: Int) throws(IndexingFailure) in
            if index[0] == 1 && index[1] == 1 {
                throw .rejected(11)
            }
        }
        let shifted = destination.shifted(by: Index([1, 1]), shape: Shape(1, 1))

        #expect(throws: IndexingFailure.rejected(11)) {
            try shifted.consume(0, at: Index([0, 0]))
        }
    }
}
