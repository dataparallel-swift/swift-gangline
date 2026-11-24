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
import GanglineMulticore
import GanglineSequential
import Synchronization
import Testing

private enum UpdateFailure: Error, Equatable {
    case rejected
}

private final class StoredObject {
    var value: Int

    init(_ value: Int) {
        self.value = value
    }
}

@Suite("Combining storage sinks")
struct CombiningPushTests {
    @Test(arguments: [false, true])
    func repeatedRoutesUpdateCurrentValues(subtract: Bool) {
        let storage = TestStorage(repeating: 20, count: 6)
        let destination = Push(into: storage.view(shape: Shape(2, 3)), combining: { (current: Int, incoming: Int) in
            subtract ? current - incoming : current + incoming
        })
        let contributions = Pull(from: [
            (Index(1, 1), 3), (Index(0, 0), 2),
            (Index(1, 1), 5), (Index(1, 1), 1),
        ])
        #expect(destination.shape == Shape(2, 3))
        scatter(into: destination, shape: contributions.shape)
            .drain(from: contributions, using: .sequential())
        #expect(Array(storage.elements) == (subtract ? [18, 20, 20, 20, 11, 20] : [22, 20, 20, 20, 29, 20]))
    }

    @Test func acceptsDifferentIncomingTypesAndOrderedNoncommutativeUpdates() {
        let storage = TestStorage(repeating: "digits:", count: 1)
        let destination = Push(into: storage.view(shape: Shape()), combining: { (current: String, incoming: Int) in
            current + String(incoming)
        })
        let contributions = Pull(from: [1, 2, 3])
        scatter(into: destination, shape: contributions.shape) { _ in Index() }
            .drain(from: contributions, using: .sequential())
        #expect(storage[0] == "digits:123")
    }

    @Test(arguments: [false, true])
    func readsOnceThenCombinesThenWritesUnlessCombinationFails(fail: Bool) throws {
        let state = Mutex((value: 10, events: [String]()))
        let coordinate = Index(1, 2)
        let storage = MutableStorageView(
            source: Pull(shape: Shape(2, 3)) { index in
                #expect(index == coordinate)
                return state.withLock {
                    $0.events.append("read")
                    return $0.value
                }
            },
            sink: Push(shape: Shape(2, 3)) { index, value in
                #expect(index == coordinate)
                state.withLock {
                    $0.events.append("write")
                    $0.value = value
                }
            }
        )
        let destination = Push(into: storage, combining: { (current: Int, incoming: Int) throws(UpdateFailure) in
            state.withLock { $0.events.append("combine") }
            #expect(current == 10)
            #expect(incoming == 3)
            if fail {
                throw .rejected
            }
            return current - incoming
        })
        #expect(state.withLock { $0.events.isEmpty })
        if fail {
            #expect(throws: UpdateFailure.rejected) {
                try destination.consume(3, at: coordinate)
            }
        } else {
            try destination.consume(3, at: coordinate)
        }
        #expect(state.withLock { $0.events } == (fail ? ["read", "combine"] : ["read", "combine", "write"]))
        #expect(state.withLock { $0.value } == (fail ? 10 : 7))
    }

    @Test func typedFailurePreservesEarlierUpdatesAndStopsSequentialDrain() {
        let storage = TestStorage(repeating: 10, count: 3)
        let destination = Push(into: storage.view(shape: Shape(3)), combining: {
            (current: Int, incoming: Int) throws(UpdateFailure) in
            if incoming < 0 {
                throw .rejected
            }
            return current + incoming
        })
        let contributions = Pull(from: [(Index(0), 1), (Index(1), 2), (Index(0), -1), (Index(2), 99)])
            .setFailureType(to: UpdateFailure.self)
        #expect(throws: UpdateFailure.rejected) {
            try scatter(into: destination, shape: contributions.shape)
                .drain(from: contributions, using: .sequential())
        }
        #expect(Array(storage.elements) == [11, 12, 10])
    }

    @Test func emptyDomainDoesNotReadCombineOrWrite() {
        let calls = Mutex(0)
        let storage = MutableStorageView(
            source: Pull(shape: Shape(2, 0)) { _ in
                calls.withLock { $0 += 1 }
                return 10
            },
            sink: Push(shape: Shape(2, 0)) { (_: Index<2>, _: Int) in calls.withLock { $0 += 1 } }
        )
        let destination = Push(into: storage, combining: { (current: Int, incoming: Int) in
            calls.withLock { $0 += 1 }
            return current + incoming
        })
        destination.drain(from: fill(shape: storage.shape, repeating: 3), using: .sequential())
        #expect(destination.shape == Shape(2, 0))
        #expect(calls.withLock { $0 } == 0)
    }

    @Test func supportsDisjointParallelUpdatesAndReuseAfterJoin() async {
        let shape = Shape(32, 32)
        let storage = TestStorage(repeating: 10, count: shape.size)
        let destination = Push(into: storage.view(shape: shape), combining: +)
        let contributions = indices(shape: shape).map { shape.linearize($0) }
        await destination.drain(from: contributions, using: .parallel())
        #expect(Array(storage.elements) == (0 ..< shape.size).map { 10 + $0 })
        await destination.drain(from: contributions, using: .parallel())
        #expect(Array(storage.elements) == (0 ..< shape.size).map { 10 + 2 * $0 })
    }

    @Test func combiningSinkRetainsOwnerAndReleasesReplacedReferences() {
        weak var owner: TestStorage<StoredObject>?
        weak var previous: StoredObject?
        weak var replacement: StoredObject?
        var destination: Push<1, Never, Int>? = {
            let storage = TestStorage(repeating: StoredObject(10), count: 1)
            owner = storage
            previous = storage[0]
            return Push(into: storage.view(shape: Shape(1)), combining: { current, incoming in
                StoredObject(current.value + incoming)
            })
        }()
        #expect(owner != nil)
        #expect(previous != nil)
        destination?.consume(3, at: Index(0))
        #expect(owner?[0].value == 13)
        #expect(previous == nil)
        replacement = owner?[0]
        destination = nil
        #expect(owner == nil)
        #expect(replacement == nil)
    }

    @Test func throwingCombineDoesNotRollBackReferencedObjectMutations() {
        let storage = TestStorage(repeating: StoredObject(10), count: 1)
        let original = storage[0]
        let destination = Push(into: storage.view(shape: Shape(1)), combining: {
            (current: StoredObject, incoming: Int) throws(UpdateFailure) -> StoredObject in
            current.value += incoming
            throw .rejected
        })
        #expect(throws: UpdateFailure.rejected) {
            try destination.consume(3, at: Index(0))
        }
        #expect(storage[0] === original)
        #expect(original.value == 13)
    }
}
