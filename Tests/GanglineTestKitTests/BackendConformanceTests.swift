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

private struct RankRecordingBackend: Backend {
    typealias Errors = CombinedErrors<ConformanceBodyFailure, Never>

    static let observedRanks = Atomic(UInt64(0))

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, Never>) {
        observedRanks.bitwiseOr(UInt64(1) << Rank, ordering: .relaxed)
        for linear in 0 ..< shape.size {
            do {
                try body(shape.delinearize(linear))
            } catch {
                throw .body(error)
            }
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
        maximumExtent: 8,
        maximumShapeSize: 64,
        seed: 0xC0FFEE
    )
}()

@Suite("Backend conformance")
struct BackendConformanceTests {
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
        RankRecordingBackend.observedRanks.store(0, ordering: .relaxed)

        await BackendConformanceCase.exactVisits.check(
            RankRecordingBackend(),
            configuration: conformanceConfiguration
        )

        #expect(RankRecordingBackend.observedRanks.load(ordering: .relaxed) == 0b1111)
    }

    @Test func exactVisitsDetectsAndShrinksAnOutOfRangeBackend() async throws {
        let failure = try #require(await evaluateExactVisitConformance(
            OutOfRangeBackend(),
            context: (),
            configuration: conformanceConfiguration
        ))

        #expect(failure.minimalValue == Shape<2>([0, 0]))
        #expect(failure.failureDescription?.contains("out-of-range") == true)
    }

    @Test func bodyFailureDetectsDuplicateVisits() async throws {
        let failure = try #require(await evaluateBodyFailureConformance(
            DuplicateAfterFailureBackend(),
            context: (),
            configuration: conformanceConfiguration
        ))

        #expect(failure.failureDescription?.contains("more than once") == true)
    }

    @Test func bodyFailureAllowsOmissionOfUnstartedIndexes() async {
        OmittingAfterFailureBackend.observedOmission.store(false, ordering: .relaxed)

        let failure = await evaluateBodyFailureConformance(
            OmittingAfterFailureBackend(),
            context: (),
            configuration: conformanceConfiguration
        )

        #expect(failure == nil)
        let observedOmission = OmittingAfterFailureBackend.observedOmission.load(ordering: .relaxed)
        #expect(observedOmission)
    }

    @Test func bodyFailureDetectsMisclassifiedErrors() async throws {
        let failure = try #require(await evaluateBodyFailureConformance(
            MisclassifyingBackend(),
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
