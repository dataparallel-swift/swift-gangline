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

import GanglineCore
import Synchronization
import Testing

// These concurrent tests use atomics for their bookkeeping because Swift 6.3's
// Linux ThreadSanitizer does not reliably recognize Synchronization.Mutex as
// synchronization and can report false races in correctly locked counters.

private enum ReferenceBodyFailure: Error, Equatable, Sendable {
    case stopped(Int)
}

@Suite("Reference test backends")
struct ReferenceBackendTests {
    @Test func taskGroupVisitsEveryIndexExactlyOnce() async throws {
        let shape = Shape<2>([7, 9])
        let visits = Atomic(UInt64(0))
        let observedDuplicate = Atomic(false)

        try await ReferenceTaskGroupBackend.parallelFor(shape) { index in
            let mask = UInt64(1) << shape.linearize(index)
            let previous = visits.bitwiseOr(mask, ordering: .relaxed).oldValue
            if previous & mask != 0 {
                observedDuplicate.store(true, ordering: .relaxed)
            }
        }

        #expect(visits.load(ordering: .relaxed) == UInt64.max >> 1)
        let duplicate = observedDuplicate.load(ordering: .relaxed)
        #expect(!duplicate)
    }

    @Test func taskGroupHandlesScalarAndEmptyShapes() async throws {
        let visits = Atomic(0)

        try await ReferenceTaskGroupBackend.parallelFor(Shape<0>([])) { _ in
            visits.wrappingAdd(1, ordering: .relaxed)
        }
        try await ReferenceTaskGroupBackend.parallelFor(Shape<2>([4, 0])) { _ in
            visits.wrappingAdd(1, ordering: .relaxed)
        }

        #expect(visits.load(ordering: .relaxed) == 1)
    }

    @Test func taskGroupExecutesBodiesInIndependentChildTasks() async throws {
        let cancelledVisits = Atomic(0)
        let visits = Atomic(0)
        // Each index has its own task; cancelling one must not cancel its
        // siblings or parent. No simultaneous execution is required.
        let parentWasCancelled = try await Task.detached {
            try await ReferenceTaskGroupBackend.parallelFor(Shape<1>([64])) { index in
                if index[0] == 0 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                if Task.isCancelled {
                    cancelledVisits.wrappingAdd(1, ordering: .relaxed)
                }
                visits.wrappingAdd(1, ordering: .relaxed)
            }
            return Task.isCancelled
        }.value

        #expect(!parentWasCancelled)
        #expect(visits.load(ordering: .relaxed) == 64)
        #expect(cancelledVisits.load(ordering: .relaxed) == 1)
    }

    @Test func taskGroupClassifiesTypedBodyFailures() async {
        await #expect(
            throws: ExecutionError<ReferenceBodyFailure, Never>.body(.stopped(7))
        ) {
            try await ReferenceTaskGroupBackend.parallelFor(Shape<1>([32])) {
                (index: Index<1>) throws(ReferenceBodyFailure) in
                if index[0] == 7 {
                    throw .stopped(index[0])
                }
            }
        }
    }

    @Test func concurrentPullTerminalsWriteDisjointBufferElements() async {
        let shape = Shape<2>([32, 32])
        let source = Pull(shape: shape) { index in
            index[0] * shape.extent[1] + index[1]
        }

        let assigned = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
        assigned.initialize(repeating: -1)
        defer {
            assigned.deinitialize()
            assigned.deallocate()
        }

        let initialized = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
        var initializedElements = false
        defer {
            if initializedElements {
                initialized.deinitialize()
            }
            initialized.deallocate()
        }

        await source.drain(into: assigned, using: ReferenceTaskGroupBackend.self)
        await source.drain(initializing: initialized, using: ReferenceTaskGroupBackend.self)
        initializedElements = true

        let expected = Array(0 ..< shape.size)
        #expect(Array(assigned) == expected)
        #expect(Array(initialized) == expected)
    }

    @Test func concurrentPushTerminalsWriteDisjointBufferElements() async {
        let shape = Shape<2>([32, 32])
        let source = Pull(shape: shape) { index in
            index[0] * shape.extent[1] + index[1]
        }

        let assigned = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
        assigned.initialize(repeating: -1)
        defer {
            assigned.deinitialize()
            assigned.deallocate()
        }

        let initialized = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
        var initializedElements = false
        defer {
            if initializedElements {
                initialized.deinitialize()
            }
            initialized.deallocate()
        }

        let assigningSink = Push(shape: shape, into: assigned)
        let initializingSink = Push(shape: shape, initializing: initialized)
        await assigningSink.drain(from: source, using: ReferenceTaskGroupBackend.self)
        await initializingSink.drain(from: source, using: ReferenceTaskGroupBackend.self)
        initializedElements = true

        let expected = Array(0 ..< shape.size)
        #expect(Array(assigned) == expected)
        #expect(Array(initialized) == expected)
    }
}
