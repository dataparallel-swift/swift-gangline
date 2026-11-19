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
import GanglineTestKit
import Synchronization
import Testing

/// A manual scheduler makes post-return work deterministic without relying on
/// sleeps or occupying cooperative executor threads while waiting for a gate.
private final class DeferredInvocations: Sendable {
    private let pending = Mutex<[@Sendable () -> Void]>([])

    func enqueue(_ invocation: @Sendable @escaping () -> Void) {
        pending.withLock { $0.append(invocation) }
    }

    func run() {
        let invocations = pending.withLock { pending in
            let result = pending
            pending.removeAll()
            return result
        }
        for invocation in invocations {
            invocation()
        }
    }
}

private struct EarlyReturnBackend: Backend {
    typealias Errors = BodyErrors<ConformanceBodyFailure>
    static var defaultContext: DeferredInvocations {
        DeferredInvocations()
    }

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing DeferredInvocations,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(BodyFailure) {
        for linear in 0 ..< shape.size {
            let index = shape.delinearize(linear)
            context.enqueue { _ = try? body(index) }
        }
    }
}

private struct LateInvokeBackend: Backend {
    typealias Errors = BodyErrors<ConformanceBodyFailure>
    static var defaultContext: DeferredInvocations {
        DeferredInvocations()
    }

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing DeferredInvocations,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(BodyFailure) {
        for linear in 0 ..< shape.size {
            let index = shape.delinearize(linear)
            do {
                try body(index)
            } catch {
                context.enqueue { _ = try? body(index) }
                throw error
            }
        }
        if shape.size > 0 {
            let index = shape.delinearize(0)
            context.enqueue { _ = try? body(index) }
        }
    }
}

private struct OutOfRangeBackend: Backend {
    typealias Errors = CombinedErrors<ConformanceBodyFailure, Never>

    static func parallelFor<let Rank: Int>(
        _: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, Never>) {
        do {
            try body(Index(repeating: -1))
        } catch {
            throw .body(error)
        }
    }
}

private struct DuplicateAfterFailureBackend: Backend {
    typealias Errors = CombinedErrors<ConformanceBodyFailure, Never>

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, Never>) {
        for linear in 0 ..< shape.size {
            let index = shape.delinearize(linear)
            do {
                try body(index)
            } catch {
                let failure = error
                _ = try? body(index)
                throw .body(failure)
            }
        }
    }
}

private struct OmittingAfterFailureBackend: Backend {
    typealias Errors = CombinedErrors<ConformanceBodyFailure, Never>

    static let observedOmission = Atomic(false)

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, Never>) {
        for linear in 0 ..< shape.size {
            do {
                try body(shape.delinearize(linear))
            } catch {
                if linear + 1 < shape.size {
                    observedOmission.store(true, ordering: .relaxed)
                }
                throw .body(error)
            }
        }
    }
}

private enum FixtureFailure: Error, Equatable, Sendable {
    case expected
    case unexpected
}

private struct LateBackendFailureBackend: Backend {
    typealias Errors = CombinedErrors<ConformanceBodyFailure, FixtureFailure>
    static var defaultContext: DeferredInvocations {
        DeferredInvocations()
    }

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing DeferredInvocations,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(Failure) {
        let index = shape.delinearize(0)
        _ = try? body(index)
        context.enqueue { _ = try? body(index) }
        throw .backend(.expected)
    }
}

private struct MisclassifyingBackend: Backend {
    typealias Errors = CombinedErrors<ConformanceBodyFailure, FixtureFailure>

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, FixtureFailure>) {
        for linear in 0 ..< shape.size {
            do {
                try body(shape.delinearize(linear))
            } catch {
                throw .backend(.expected)
            }
        }
    }
}

private struct FailureFixtureBackend: Backend {
    typealias Errors = CombinedErrors<ConformanceBodyFailure, FixtureFailure>

    enum Context: Sendable {
        case classification
        case raceBackendWins
        case raceBodyWins
        case partialProgress
    }

    static let defaultContext = Context.classification

    private static func runConcurrently<let Rank: Int, BodyFailure: Error>(
        _ shape: Shape<Rank>,
        count: Int,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async -> BodyFailure? {
        await withTaskGroup(of: BodyFailure?.self) { group in
            for linear in 0 ..< count {
                let index = shape.delinearize(linear)
                group.addTask {
                    do {
                        try body(index)
                        return nil
                    } catch let failure as BodyFailure {
                        return failure
                    } catch {
                        preconditionFailure("typed body threw an unexpected error type")
                    }
                }
            }

            var firstFailure: BodyFailure?
            for await failure in group where firstFailure == nil {
                firstFailure = failure
            }
            return firstFailure
        }
    }

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, FixtureFailure>) {
        switch context {
        case .classification:
            throw .backend(.expected)
        case .raceBackendWins:
            do {
                try body(shape.delinearize(0))
            } catch {
                // This fixture models a concurrent backend failure winning the race.
                throw .backend(.expected)
            }
            throw .backend(.expected)
        case .raceBodyWins:
            do {
                try body(shape.delinearize(0))
            } catch {
                // This fixture models the body's error winning the same race.
                throw .body(error)
            }
        case .partialProgress:
            let completedCount = max(1, shape.size / 2)
            if let failure = await runConcurrently(shape, count: completedCount, body) {
                throw .body(failure)
            }
            throw .backend(.expected)
        }
    }
}

private final class RankRecorder: Sendable {
    let observed = Atomic(UInt64(0))
    let sawLargeShape = Atomic(false)
    let sawMultipleFailures = Atomic(false)
}

private struct RecordingBackend: Backend {
    typealias Errors = BodyErrors<ConformanceBodyFailure>
    static var defaultContext: RankRecorder {
        RankRecorder()
    }

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with recorder: borrowing RankRecorder,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(BodyFailure) {
        recorder.observed.bitwiseOr(UInt64(1) << Rank, ordering: .relaxed)
        if shape.size > 64 {
            recorder.sawLargeShape.store(true, ordering: .relaxed)
        }
        var firstFailure: BodyFailure?
        var failureCount = 0
        for linear in 0 ..< shape.size {
            do {
                try body(shape.delinearize(linear))
            } catch {
                failureCount += 1
                if firstFailure == nil {
                    firstFailure = error
                }
            }
        }
        if failureCount > 1 {
            recorder.sawMultipleFailures.store(true, ordering: .relaxed)
        }
        if let firstFailure {
            throw firstFailure
        }
    }
}

private let conformanceConfiguration: BackendConformanceConfiguration = {
    let environment = ProcessInfo.processInfo.environment
    if let iterationCount = environment["GANGLINE_BACKEND_CONFORMANCE_ITERATIONS"]
        .flatMap(Int.init)
    {
        return .stress(iterationCount: iterationCount, seed: 0xC0FFEE)
    }
    return BackendConformanceConfiguration(
        iterationCount: 100,
        maximumExtent: 16,
        maximumShapeSize: 256,
        seed: 0xC0FFEE
    )
}()

@Suite("Backend conformance")
struct BackendConformanceTests {
    @Test(arguments: [false, true])
    func completionBarrierRejectsEarlyReturn(releaseWork: Bool) async throws {
        let scheduler = DeferredInvocations()
        let failure = try #require(await evaluateCompletionBarrierConformance(
            backend: EarlyReturnBackend(), context: scheduler,
            configuration: BackendConformanceConfiguration(
                iterationCount: 1, maximumShrinkCount: 0, seed: 42
            ),
            settle: {
                if releaseWork {
                    scheduler.run()
                }
            }
        ))
        #expect(failure.failureDescription?.contains(releaseWork ? "after parallelFor" : "expected") == true)
        scheduler.run()
    }

    @Test func completionBarrierRejectsLateInvocationAfterSuccess() async throws {
        let scheduler = DeferredInvocations()
        let failure = try #require(await evaluateCompletionBarrierConformance(
            backend: LateInvokeBackend(), context: scheduler,
            configuration: BackendConformanceConfiguration(
                iterationCount: 1, maximumShrinkCount: 0, seed: 42
            ),
            settle: { scheduler.run() }
        ))
        #expect(failure.failureDescription?.contains("after parallelFor") == true)
    }

    @Test func bodyFailureRejectsLateInvocationAfterThrow() async throws {
        let scheduler = DeferredInvocations()
        let failure = try #require(await evaluateBodyFailureConformance(
            backend: LateInvokeBackend(), context: scheduler,
            configuration: BackendConformanceConfiguration(
                iterationCount: 1, maximumShrinkCount: 0, seed: 42
            ),
            settle: { scheduler.run() }
        ))
        #expect(failure.failureDescription?.contains("after parallelFor") == true)
    }

    @Test func backendFailureRejectsLateInvocationAfterThrow() async throws {
        let scheduler = DeferredInvocations()
        let failure = try #require(await evaluateBackendFailureConformance(
            .completionBarrier, LateBackendFailureBackend(),
            fixture: BackendFailureConformanceFixture(context: scheduler, expectedFailure: .expected),
            configuration: BackendConformanceConfiguration(
                iterationCount: 1, maximumShrinkCount: 0, seed: 42
            ),
            settle: { scheduler.run() }
        ))
        #expect(failure.failureDescription?.contains("after parallelFor") == true)
    }

    @Test func completionSnapshotCannotBeRepairedByFinishingAfterReturn() async throws {
        let state = ConformanceVisitState(count: 1)
        let storage = ConformanceWriteStorage(count: 1)
        let visit = try #require(state.begin(Index(0), in: Shape(1)))
        storage.write(linearIndex: visit)
        await #expect(throws: CompletionBarrierViolation.activeBodies(1)) {
            try await state.finish(storage: storage, settle: { state.complete(visit) })
        }
    }

    @Test func observationWindowSurvivesCallerCancellation() async {
        let elapsed = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            let start = ContinuousClock.now
            await settleConformanceWork()
            return start.duration(to: .now)
        }.value
        #expect(elapsed >= .milliseconds(2))
    }

    @Test func completionBarrierChecksPublishedWrites() async throws {
        let state = ConformanceVisitState(count: 1)
        let storage = ConformanceWriteStorage(count: 1)
        let visit = try #require(state.begin(Index(0), in: Shape(1)))
        state.complete(visit)
        await #expect(throws: CompletionBarrierViolation.invisibleWrite(0)) {
            try await state.finish(storage: storage, settle: {})
        }
    }

    @Test func visitTrackingCrossesWordBoundaries() {
        for count in [0, 1, 63, 64, 65, 128, 257] {
            let bits = ConformanceBitSet(count: count)
            for linear in 0 ..< count {
                #expect(!bits.insert(linear))
                #expect(bits.insert(linear))
                #expect(bits.contains(linear))
            }
            #expect(bits.snapshot() == expectedVisitMask(count: count))
            #expect(!bits.contains(-1))
            #expect(!bits.contains(count))
        }
    }

    @Test(arguments: BackendConformanceCase.allCases)
    func generatedChecksExerciseLargeDomains(test: BackendConformanceCase) async {
        let recorder = RankRecorder()
        await test.check(
            RecordingBackend(), context: recorder,
            configuration: BackendConformanceConfiguration(
                iterationCount: 20, maximumExtent: 128, maximumShapeSize: 257, seed: 42
            )
        )
        let sawLargeShape = recorder.sawLargeShape.load(ordering: .relaxed)
        #expect(sawLargeShape)
        if test != .exactVisits {
            let sawMultipleFailures = recorder.sawMultipleFailures.load(ordering: .relaxed)
            #expect(sawMultipleFailures)
        }
    }

    @Test(arguments: [BackendConformanceCase.bodyFailure, .completionBarrier])
    func failureChecksCoverScalarThroughRankThreeShapes(test: BackendConformanceCase) async {
        // Independent contexts avoid sharing the recorder with the exact-visit
        // check, which Swift Testing can run concurrently.
        let ranks = RankRecorder()
        await test.check(
            RecordingBackend(), context: ranks,
            configuration: BackendConformanceConfiguration(iterationCount: 5, seed: 42)
        )
        #expect(ranks.observed.load(ordering: .relaxed) == 0b1111)
    }

    @Test func stressConfigurationRaisesTheDefaultIterationCount() {
        let configuration = BackendConformanceConfiguration.stress(seed: 0x5EED)

        #expect(configuration.iterationCount == 1000)
        #expect(configuration.seed == 0x5EED)
    }

    @Test(
        "Reference sequential backend: ",
        arguments: BackendConformanceCase.allCases
    )
    func referenceSequential(test: BackendConformanceCase) async {
        await test.check(
            ReferenceSequentialBackend<ConformanceBodyFailure>(),
            configuration: conformanceConfiguration
        )
    }

    @Test(
        "Reference task-group backend: ",
        arguments: BackendConformanceCase.allCases
    )
    func referenceTaskGroup(test: BackendConformanceCase) async {
        await test.check(
            ReferenceTaskGroupBackend<ConformanceBodyFailure>(),
            configuration: conformanceConfiguration
        )
    }

    @Test(
        "Backend-failure fixture: ",
        arguments: BackendFailureConformanceCase.allCases
    )
    func backendFailureFixture(test: BackendFailureConformanceCase) async {
        let context: FailureFixtureBackend.Context = switch test {
        case .classification:
            .classification
        case .racedWithBodyFailure:
            .raceBackendWins
        case .completionBarrier:
            .partialProgress
        }
        await test.check(
            FailureFixtureBackend(),
            fixture: BackendFailureConformanceFixture(
                context: context,
                expectedFailure: FixtureFailure.expected
            ),
            configuration: conformanceConfiguration
        )
    }

    @Test func exactVisitsCoversScalarThroughRankThreeShapes() async {
        let ranks = RankRecorder()

        await BackendConformanceCase.exactVisits.check(
            RecordingBackend(), context: ranks,
            configuration: conformanceConfiguration
        )

        #expect(ranks.observed.load(ordering: .relaxed) == 0b1111)
    }

    @Test func exactVisitsDetectsAndShrinksAnOutOfRangeBackend() async throws {
        let failure = try #require(await evaluateExactVisitConformance(
            OutOfRangeBackend(),
            context: (),
            configuration: conformanceConfiguration
        ))

        #expect(failure.minimalValue == Shape(0, 0))
        #expect(failure.failureDescription?.contains("out-of-range") == true)
    }

    @Test func bodyFailureDetectsDuplicateVisits() async throws {
        let failure = try #require(await evaluateBodyFailureConformance(
            backend: DuplicateAfterFailureBackend(),
            context: (),
            configuration: conformanceConfiguration
        ))

        #expect(failure.failureDescription?.contains("more than once") == true)
    }

    @Test func bodyFailureAllowsOmissionOfUnstartedIndexes() async {
        OmittingAfterFailureBackend.observedOmission.store(false, ordering: .relaxed)

        let failure = await evaluateBodyFailureConformance(
            backend: OmittingAfterFailureBackend(),
            context: (),
            configuration: conformanceConfiguration
        )

        #expect(failure == nil)
        let observedOmission = OmittingAfterFailureBackend.observedOmission.load(ordering: .relaxed)
        #expect(observedOmission)
    }

    @Test func bodyFailureDetectsMisclassifiedErrors() async throws {
        let failure = try #require(await evaluateBodyFailureConformance(
            backend: MisclassifyingBackend(),
            context: (),
            configuration: conformanceConfiguration
        ))

        #expect(failure.failureDescription?.contains("misclassified") == true)
    }

    @Test func backendFailureFixtureRejectsUnexpectedFailure() async throws {
        let failure = try #require(await evaluateBackendFailureConformance(
            .classification,
            FailureFixtureBackend(),
            fixture: BackendFailureConformanceFixture(
                context: .classification,
                expectedFailure: FixtureFailure.unexpected
            ),
            configuration: conformanceConfiguration
        ))

        #expect(failure.failureDescription?.contains("did not match") == true)
    }

    @Test func racedFailureAlsoAcceptsTheBodyOrigin() async {
        let failure = await evaluateBackendFailureConformance(
            .racedWithBodyFailure,
            FailureFixtureBackend(),
            fixture: BackendFailureConformanceFixture(
                context: .raceBodyWins,
                expectedFailure: FixtureFailure.expected
            ),
            configuration: conformanceConfiguration
        )

        #expect(failure == nil)
    }
}
