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
    @Test func valueRoutesIgnoreSourceCoordinatesAndRemainLazy() {
        let calls = Mutex<[(Index<1>, Int)]>([])
        let destination = Push<1, Never, Int>(shape: Shape(3)) { index, value in
            calls.withLock { $0.append((index, value)) }
        }
        let sink = scatter(into: destination, shape: Shape(2, 2))

        #expect(sink.shape == Shape(2, 2))
        #expect(calls.withLock { $0.isEmpty })
        sink.consume((Index(2), 17), at: Index(0, 0))
        sink.consume((Index(0), 23), at: Index(0, 0))

        let received = calls.withLock { $0 }
        #expect(received.map { $0.0 } == [Index(2), Index(0)])
        #expect(received.map { $0.1 } == [17, 23])
    }

    @Test func valueRoutesChangeRanks() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: -1)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let destination = Push(shape: Shape(2, 2), into: buffer)
        let sink = scatter(into: destination, shape: Shape(4))
        let values = Pull(from: [
            (Index(1, 1), 10), (Index(0, 1), 20),
            (Index(1, 0), 30), (Index(0, 0), 40),
        ])
        sink.drain(from: values, using: .sequential())

        #expect(Array(buffer) == [40, 20, 30, 10])

        let scalar = scatter(into: destination, shape: Shape())
        scalar.drain(from: fill(shape: scalar.shape, repeating: (Index(1, 0), 99)), using: .sequential())
        #expect(buffer[2] == 99)
    }

    @Test func valueRoutesSupportEmptyInputsAndDiscardDestinations() {
        let calls = Mutex(0)
        let destination = Push<0, Never, Int>(shape: Shape()) { _, _ in
            calls.withLock { $0 += 1 }
        }
        let empty = scatter(into: destination, shape: Shape(3, 0))
        empty.drain(from: fill(shape: empty.shape, repeating: (Index(), 7)), using: .sequential())
        #expect(calls.withLock { $0 } == 0)

        let sink = scatter(into: destination, shape: Shape(1))
        sink.drain(from: fill(shape: sink.shape, repeating: (Index(), 7)), using: .sequential())
        #expect(calls.withLock { $0 } == 1)

        let ignored = scatter(into: discard(shape: Shape(2, 3), as: String.self), shape: Shape(2))
        ignored.drain(from: Pull(from: [(Index(1, 2), "a"), (Index(0, 0), "b")]), using: .sequential())
    }

    @Test func valueRoutesPreserveTypedDestinationFailuresAndFanoutOrder() {
        let destination = Push<1, ScatterFailure, Int>(shape: Shape(3)) {
            (index: Index<1>, _: Int) throws(ScatterFailure) in
            throw .rejected(index[0])
        }
        let calls = Mutex(0)
        let second = Push<1, ScatterFailure, (Index<1>, Int)>(shape: Shape(1)) { _, _ in
            calls.withLock { $0 += 1 }
        }
        let sink = scatter(into: destination, shape: second.shape) &&& second

        #expect(throws: ScatterFailure.rejected(2)) {
            try sink.drain(from: fill(shape: sink.shape, repeating: (Index(2), 42))
                .setFailureType(to: ScatterFailure.self), using: .sequential())
        }
        #expect(calls.withLock { $0 } == 0)
    }

    @Test func valueRoutesAccumulateAndFanOutWithoutReproducingTheSource() {
        let bins = UnsafeMutableBufferPointer<Double>.allocate(capacity: 3)
        let audit = UnsafeMutableBufferPointer<Double>.allocate(capacity: 4)
        bins.initialize(repeating: 0)
        audit.initialize(repeating: 0)
        defer {
            bins.deinitialize()
            bins.deallocate()
            audit.deinitialize()
            audit.deallocate()
        }

        let calls = Mutex(0)
        let source = Pull(from: [(2, 1.5), (0, 2.0), (2, 0.5), (1, 3.0)]).map { bin, weight in
            calls.withLock { $0 += 1 }
            return (Index(bin), weight)
        }
        let storage = MutableStorageView(source: Pull(from: UnsafeBufferPointer(bins)), sink: Push(into: bins))
        let accumulating = Push(into: storage, combining: +)
        let routed = scatter(into: accumulating, shape: source.shape)
        let recorded = Push(into: audit).contramap { (pair: (Index<1>, Double)) in pair.1 }

        #expect(calls.withLock { $0 } == 0)
        (routed &&& recorded).drain(from: source, using: .sequential())
        #expect(calls.withLock { $0 } == 4)
        #expect(Array(bins) == [2, 3, 2])
        #expect(Array(audit) == [1.5, 2, 0.5, 3])
    }

    @Test func routesPermutation() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let sink = scatter(into: Push(into: buffer), shape: Shape(4)) { index in
            Index(3 - index[0])
        }
        sink.drain(from: Pull(from: [1, 2, 3, 4]), using: .sequential())

        #expect(Array(buffer) == [4, 3, 2, 1])
    }

    @Test func changesRank() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let destination = Push(shape: Shape(4), into: buffer)
        let sink = scatter(into: destination, shape: Shape(2, 2)) { index in
            Index(index[1] * 2 + index[0])
        }
        let source = Pull(shape: sink.shape) { index in
            index[0] * 10 + index[1]
        }
        sink.drain(from: source, using: .sequential())

        #expect(sink.shape == Shape(2, 2))
        #expect(Array(buffer) == [0, 10, 1, 11])
    }

    @Test func dropsNilRoutesAndRemainsLazy() {
        let mappings = Mutex(0)
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: -1)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let sink = scatter(into: Push(into: buffer), shape: Shape(4)) { index in
            mappings.withLock { $0 += 1 }
            return index[0].isMultiple(of: 2) ? index : nil
        }

        #expect(mappings.withLock { $0 } == 0)
        sink.drain(from: Pull(from: [10, 11, 12, 13]), using: .sequential())
        #expect(mappings.withLock { $0 } == 4)
        #expect(Array(buffer) == [10, -1, 12, -1])
    }

    @Test func indexMappingMayThrowSharedFailure() {
        let destination = Push<1, ScatterFailure, Int>(shape: Shape(3)) { _, _ in }
        let sink = scatter(into: destination, shape: Shape(3)) {
            (index: Index<1>) throws(ScatterFailure) -> Index<1>? in
            if index[0] == 1 {
                throw .rejected(index[0])
            }
            return index
        }

        #expect(throws: ScatterFailure.rejected(1)) {
            try sink.consume(7, at: Index([1]))
        }
    }

    @Test func preservesDestinationFailure() {
        let destination = Push<1, ScatterFailure, Int>(shape: Shape(3)) {
            (index: Index<1>, _: Int) throws(ScatterFailure) in
            if index[0] == 2 {
                throw .rejected(index[0])
            }
        }
        let sink = scatter(into: destination, shape: Shape(3)) {
            (index: Index<1>) throws(ScatterFailure) -> Index<1>? in
            Index(2 - index[0])
        }

        #expect(throws: ScatterFailure.rejected(2)) {
            try sink.consume(7, at: Index([0]))
        }
    }
}
