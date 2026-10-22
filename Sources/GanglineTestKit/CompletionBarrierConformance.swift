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

    package func firstMismatch(in visitMask: UInt64) -> Int? {
        for linear in buffer.indices where visitMask & (UInt64(1) << linear) != 0 {
            if buffer[linear] != linear + 1 {
                return linear
            }
        }
        return nil
    }
}

package final class ConformanceVisitState: Sendable {
    package let visits = Atomic(UInt64(0))
    package let completions = Atomic(UInt64(0))
    package let observedDuplicate = Atomic(false)
    package let observedOutOfRange = Atomic(false)

    package func begin<let Rank: Int>(
        _ index: Index<Rank>,
        in shape: Shape<Rank>
    ) -> (linear: Int, mask: UInt64)? {
        guard shape.contains(index) else {
            observedOutOfRange.store(true, ordering: .relaxed)
            return nil
        }
        let linear = shape.linearize(index)
        let mask = UInt64(1) << linear
        let previous = visits.bitwiseOr(mask, ordering: .relaxed).oldValue
        if previous & mask != 0 {
            observedDuplicate.store(true, ordering: .relaxed)
            return nil
        }
        return (linear, mask)
    }

    package func complete(_ mask: UInt64) {
        completions.bitwiseOr(mask, ordering: .relaxed)
    }
}

package enum CompletionBarrierViolation: Error, CustomStringConvertible {
    case returnedSuccessAfterBodyFailure
    case outOfRange
    case duplicate
    case missingVisit(expected: UInt64, actual: UInt64)
    case unfinishedBodies(started: UInt64, completed: UInt64)
    case invisibleWrite(Int)
    case backendFailure(String)
    case wrongBodyFailure(expected: Int, actual: Int)

    package var description: String {
        switch self {
        case .returnedSuccessAfterBodyFailure:
            "backend returned success after a body invocation threw"
        case .outOfRange:
            "backend invoked the body with an out-of-range index"
        case .duplicate:
            "backend invoked a body more than once"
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
    expectedVisits: UInt64? = nil
) throws {
    if state.observedOutOfRange.load(ordering: .relaxed) {
        throw CompletionBarrierViolation.outOfRange
    }
    if state.observedDuplicate.load(ordering: .relaxed) {
        throw CompletionBarrierViolation.duplicate
    }

    let visits = state.visits.load(ordering: .relaxed)
    if let expectedVisits, visits != expectedVisits {
        throw CompletionBarrierViolation.missingVisit(expected: expectedVisits, actual: visits)
    }
    let completions = state.completions.load(ordering: .relaxed)
    if completions != visits {
        throw CompletionBarrierViolation.unfinishedBodies(started: visits, completed: completions)
    }
    if let mismatch = storage.firstMismatch(in: visits) {
        throw CompletionBarrierViolation.invisibleWrite(mismatch)
    }
}

package func evaluateCompletionBarrierConformance<B: Backend>(
    _: B,
    context: B.Context,
    configuration: BackendConformanceConfiguration
) async -> PropertyFailure<BodyFailureScenario<2>>? where B.BodyFailure == ConformanceBodyFailure {
    let generator: Generator<BodyFailureScenario<2>> = bodyFailureScenarioGenerator(
        configuration: configuration
    )

    return await evaluateProperty(
        generator,
        configuration: PropertyConfiguration(
            testCount: configuration.iterationCount,
            maximumSize: configuration.maximumShapeSize,
            maximumShrinkCount: configuration.maximumShrinkCount,
            seed: configuration.seed.map(PropertySeed.init) ?? .random()
        )
    ) { scenario in
        let successState = ConformanceVisitState()
        let successStorage = ConformanceWriteStorage(count: scenario.shape.size)
        var successFailure: ExecutionError<ConformanceBodyFailure, B.BackendFailure>?

        do {
            try await B.parallelFor(scenario.shape, with: context) { index in
                guard let visit = successState.begin(index, in: scenario.shape) else {
                    return
                }
                successStorage.write(linearIndex: visit.linear)
                successState.complete(visit.mask)
            }
            successFailure = nil
        } catch let error as B.Failure {
            successFailure = B.Errors.classify(error)
        } catch {
            preconditionFailure("typed backend execution threw an unexpected error type")
        }

        if let successFailure {
            switch successFailure {
            case let .backend(failure):
                throw CompletionBarrierViolation.backendFailure(String(describingForTest: failure))
            case let .body(failure):
                throw failure
            }
        }
        try validateCompletionBarrier(
            state: successState,
            storage: successStorage,
            expectedVisits: expectedVisitMask(count: scenario.shape.size)
        )

        let failureState = ConformanceVisitState()
        let failureStorage = ConformanceWriteStorage(count: scenario.shape.size)
        var executionFailure: ExecutionError<ConformanceBodyFailure, B.BackendFailure>?

        do {
            try await B.parallelFor(scenario.shape, with: context) { index throws(ConformanceBodyFailure) in
                guard let visit = failureState.begin(index, in: scenario.shape) else {
                    return
                }
                defer { failureState.complete(visit.mask) }
                failureStorage.write(linearIndex: visit.linear)
                if visit.linear == scenario.failureLinearIndex {
                    throw ConformanceBodyFailure(linearIndex: visit.linear)
                }
            }
            executionFailure = nil
        } catch let error as B.Failure {
            executionFailure = B.Errors.classify(error)
        } catch {
            preconditionFailure("typed backend execution threw an unexpected error type")
        }

        guard let executionFailure else {
            throw CompletionBarrierViolation.returnedSuccessAfterBodyFailure
        }
        switch executionFailure {
        case let .body(failure):
            if failure.linearIndex != scenario.failureLinearIndex {
                throw CompletionBarrierViolation.wrongBodyFailure(
                    expected: scenario.failureLinearIndex,
                    actual: failure.linearIndex
                )
            }
        case let .backend(failure):
            throw CompletionBarrierViolation.backendFailure(String(describingForTest: failure))
        }
        try validateCompletionBarrier(state: failureState, storage: failureStorage)
        return true
    }
}

package func checkCompletionBarrier<B: Backend>(
    _ backend: B,
    context: B.Context,
    configuration: BackendConformanceConfiguration,
    sourceLocation: SourceLocation
) async where B.BodyFailure == ConformanceBodyFailure {
    if let failure = await evaluateCompletionBarrierConformance(
        backend,
        context: context,
        configuration: configuration
    ) {
        recordPropertyFailure(failure, sourceLocation: sourceLocation)
    }
}
