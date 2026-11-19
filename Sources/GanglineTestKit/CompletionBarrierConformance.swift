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

import Foundation
import GanglineCore
import Synchronization
import Testing

/// Callers write only after begin accepts a unique in-range slot. Reads use an
/// acquired completion snapshot; retained bodies keep this allocation alive even
/// when a deliberately broken backend outlives the observer.
package final class ConformanceWriteStorage: @unchecked Sendable {
    private let buffer: UnsafeMutableBufferPointer<Int>

    package init(count: Int) {
        buffer = .allocate(capacity: count)
        buffer.initialize(repeating: 0)
    }

    deinit {
        buffer.deinitialize()
        buffer.deallocate()
    }

    package func write(linearIndex: Int) {
        buffer[linearIndex] = linearIndex + 1
    }

    package func firstMismatch(in visits: [UInt64]) -> Int? {
        for linear in buffer.indices where visits[linear / 64] & (UInt64(1) << (linear % 64)) != 0 {
            if buffer[linear] != linear + 1 {
                return linear
            }
        }
        return nil
    }
}

package final class ConformanceBitSet: Sendable {
    private final class Word: Sendable {
        let value = Atomic(UInt64(0))
    }

    private let words: [Word]

    package init(count: Int) {
        words = (0 ..< (count / 64 + (count % 64 == 0 ? 0 : 1))).map { _ in Word() }
    }

    /// Returns whether this index was already present.
    package func insert(_ linear: Int) -> Bool {
        let mask = UInt64(1) << (linear % 64)
        return words[linear / 64].value.bitwiseOr(mask, ordering: .releasing).oldValue & mask != 0
    }

    package func snapshot() -> [UInt64] {
        words.map { $0.value.load(ordering: .acquiring) }
    }

    package func contains(_ linear: Int) -> Bool {
        let snapshot = snapshot()
        return linear >= 0 && linear / 64 < snapshot.count
            && snapshot[linear / 64] & (UInt64(1) << (linear % 64)) != 0
    }
}

package final class ConformanceVisitState: Sendable {
    package let visits: ConformanceBitSet
    package let completions: ConformanceBitSet
    package let observedDuplicate = Atomic(false)
    package let observedOutOfRange = Atomic(false)
    // The sign bit closes entry; the remaining bits count active invocations.
    // One atomic transition captures unfinished work without racing completion.
    private let lifecycle = Atomic(Int(0))
    private let observedLateEntry = Atomic(false)
    private let delayedBody = Atomic(false)

    package init(count: Int) {
        visits = ConformanceBitSet(count: count)
        completions = ConformanceBitSet(count: count)
    }

    package func begin<let Rank: Int>(
        _ index: Index<Rank>,
        in shape: Shape<Rank>
    ) -> Int? {
        if lifecycle.wrappingAdd(1, ordering: .sequentiallyConsistent).oldValue < 0 {
            observedLateEntry.store(true, ordering: .relaxed)
        }
        guard shape.contains(index) else {
            observedOutOfRange.store(true, ordering: .relaxed)
            lifecycle.wrappingSubtract(1, ordering: .sequentiallyConsistent)
            return nil
        }
        let linear = shape.linearize(index)
        if visits.insert(linear) {
            observedDuplicate.store(true, ordering: .relaxed)
            lifecycle.wrappingSubtract(1, ordering: .sequentiallyConsistent)
            return nil
        }
        // No gate depends on another task making progress: even a serial backend
        // or a one-thread cooperative executor can finish this bounded delay.
        if !delayedBody.exchange(true, ordering: .relaxed) {
            Thread.sleep(forTimeInterval: 0.0001)
        }
        return linear
    }

    package func complete(_ linear: Int) {
        _ = completions.insert(linear)
        lifecycle.wrappingSubtract(1, ordering: .sequentiallyConsistent)
    }

    package func finish(
        storage: ConformanceWriteStorage,
        expectedVisits: [UInt64]? = nil,
        settle: @Sendable () async -> Void = settleConformanceWork
    ) async throws {
        let activeAtReturn = lifecycle.bitwiseOr(Int.min, ordering: .sequentiallyConsistent).oldValue
        let visitsAtReturn = visits.snapshot()
        let completionsAtReturn = completions.snapshot()
        await settle()
        if observedLateEntry.load(ordering: .relaxed) {
            throw CompletionBarrierViolation.lateInvocation
        }
        if activeAtReturn != 0 {
            throw CompletionBarrierViolation.activeBodies(activeAtReturn)
        }
        try validateCompletionBarrier(
            state: self, storage: storage, expectedVisits: expectedVisits,
            visits: visitsAtReturn, completions: completionsAtReturn
        )
    }
}

package func settleConformanceWork() async {
    // A backend may cancel the calling task. Its cancellation must not skip
    // the observation window; only the timer runs detached, never body work.
    await Task.detached {
        try? await Task.sleep(for: .milliseconds(2))
    }.value
}

package enum CompletionBarrierViolation: Error, Equatable, CustomStringConvertible {
    case returnedSuccessAfterBodyFailure
    case outOfRange
    case duplicate
    case lateInvocation
    case activeBodies(Int)
    case missingVisit(expected: [UInt64], actual: [UInt64])
    case unfinishedBodies(started: [UInt64], completed: [UInt64])
    case invisibleWrite(Int)
    case backendFailure(String)
    case wrongBodyFailure(expected: String, actual: Int)

    package var description: String {
        switch self {
        case .returnedSuccessAfterBodyFailure:
            "backend returned success after a body invocation threw"
        case .outOfRange:
            "backend invoked the body with an out-of-range index"
        case .duplicate:
            "backend invoked a body more than once"
        case .lateInvocation:
            "backend invoked the body after parallelFor returned or threw"
        case let .activeBodies(count):
            "backend returned with \(count) unfinished bodies"
        case let .missingVisit(expected, actual):
            "successful execution visited mask \(actual); expected \(expected)"
        case let .unfinishedBodies(started, completed):
            "backend returned with started mask \(started) but completed mask \(completed)"
        case let .invisibleWrite(linear):
            "write from completed body at linear index \(linear) was not visible"
        case let .backendFailure(failure):
            "backend failed in a context expected to fail only through the body: \(failure)"
        case let .wrongBodyFailure(expected, actual):
            "backend returned body failure \(actual); expected \(expected)"
        }
    }
}

package func validateCompletionBarrier(
    state: ConformanceVisitState,
    storage: ConformanceWriteStorage,
    expectedVisits: [UInt64]? = nil,
    visits: [UInt64],
    completions: [UInt64]
) throws {
    if state.observedOutOfRange.load(ordering: .relaxed) {
        throw CompletionBarrierViolation.outOfRange
    }
    if state.observedDuplicate.load(ordering: .relaxed) {
        throw CompletionBarrierViolation.duplicate
    }

    if let expectedVisits, visits != expectedVisits {
        throw CompletionBarrierViolation.missingVisit(expected: expectedVisits, actual: visits)
    }
    if completions != visits {
        throw CompletionBarrierViolation.unfinishedBodies(started: visits, completed: completions)
    }
    // Only read slots published by the completion snapshot. A violating backend
    // may still be writing other slots; duplicates never reach the raw storage.
    if let mismatch = storage.firstMismatch(in: completions) {
        throw CompletionBarrierViolation.invisibleWrite(mismatch)
    }
}

package func evaluateCompletionBarrierConformance<let Rank: Int, B: Backend>(
    _: Shape<Rank>.Type = Shape<2>.self,
    backend _: B,
    context: B.Context,
    configuration: BackendConformanceConfiguration,
    settle: @Sendable () async -> Void = settleConformanceWork
) async -> PropertyFailure<BodyFailureScenario<Rank>>? where B.BodyFailure == ConformanceBodyFailure {
    let generator: Generator<BodyFailureScenario<Rank>> = bodyFailureScenarioGenerator(
        configuration: configuration
    )

    return await evaluateProperty(
        generator,
        configuration: PropertyConfiguration(
            testCount: Rank == 0 ? 1 : configuration.iterationCount,
            maximumSize: configuration.maximumShapeSize,
            maximumShrinkCount: configuration.maximumShrinkCount,
            seed: configuration.seed.map(PropertySeed.init) ?? .random()
        )
    ) { scenario in
        let successState = ConformanceVisitState(count: scenario.shape.size)
        let successStorage = ConformanceWriteStorage(count: scenario.shape.size)
        var successFailure: ExecutionError<ConformanceBodyFailure, B.BackendFailure>?

        do {
            try await B.parallelFor(scenario.shape, with: context) { index in
                guard let visit = successState.begin(index, in: scenario.shape) else {
                    return
                }
                successStorage.write(linearIndex: visit)
                successState.complete(visit)
            }
            successFailure = nil
        } catch let error as B.Failure {
            successFailure = B.Errors.classify(error)
        } catch {
            preconditionFailure("typed backend execution threw an unexpected error type")
        }

        try await successState.finish(
            storage: successStorage,
            expectedVisits: successFailure == nil ? expectedVisitMask(count: scenario.shape.size) : nil,
            settle: settle
        )
        if let successFailure {
            switch successFailure {
            case let .backend(failure):
                throw CompletionBarrierViolation.backendFailure(String(describingForTest: failure))
            case let .body(failure):
                throw failure
            }
        }

        let failureState = ConformanceVisitState(count: scenario.shape.size)
        let failureStorage = ConformanceWriteStorage(count: scenario.shape.size)
        var executionFailure: ExecutionError<ConformanceBodyFailure, B.BackendFailure>?

        do {
            try await B.parallelFor(scenario.shape, with: context) { index throws(ConformanceBodyFailure) in
                guard let visit = failureState.begin(index, in: scenario.shape) else {
                    return
                }
                defer { failureState.complete(visit) }
                failureStorage.write(linearIndex: visit)
                if scenario.fails(at: visit) {
                    throw ConformanceBodyFailure(linearIndex: visit)
                }
            }
            executionFailure = nil
        } catch let error as B.Failure {
            executionFailure = B.Errors.classify(error)
        } catch {
            preconditionFailure("typed backend execution threw an unexpected error type")
        }

        try await failureState.finish(storage: failureStorage, settle: settle)
        guard let executionFailure else {
            throw CompletionBarrierViolation.returnedSuccessAfterBodyFailure
        }
        switch executionFailure {
        case let .body(failure):
            if !scenario.fails(at: failure.linearIndex) {
                throw CompletionBarrierViolation.wrongBodyFailure(
                    expected: scenario.description,
                    actual: failure.linearIndex
                )
            }
        case let .backend(failure):
            throw CompletionBarrierViolation.backendFailure(String(describingForTest: failure))
        }
        return true
    }
}

package func checkCompletionBarrier<B: Backend>(
    _ backend: B,
    context: B.Context,
    configuration: BackendConformanceConfiguration,
    sourceLocation: SourceLocation
) async where B.BodyFailure == ConformanceBodyFailure {
    await checkRank(Shape<0>.self)
    await checkRank(Shape<1>.self)
    await checkRank(Shape<2>.self)
    await checkRank(Shape<3>.self)

    func checkRank<let Rank: Int>(_ rank: Shape<Rank>.Type) async {
        if let failure = await evaluateCompletionBarrierConformance(
            rank, backend: backend, context: context, configuration: configuration
        ) {
            recordPropertyFailure(failure, sourceLocation: sourceLocation)
        }
    }
}
