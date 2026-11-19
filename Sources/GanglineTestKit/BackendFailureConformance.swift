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
import Testing

private enum BackendFailureViolation: Error, CustomStringConvertible {
    case returnedSuccess
    case unexpectedBackendFailure(String)
    case noBodyStarted
    case wrongBodyFailure(Int)

    var description: String {
        switch self {
        case .returnedSuccess:
            "backend returned success instead of the configured backend failure"
        case let .unexpectedBackendFailure(failure):
            "backend returned a failure that did not match the fixture: \(failure)"
        case .noBodyStarted:
            "failure fixture did not start a body, so the requested race or barrier was not exercised"
        case let .wrongBodyFailure(linear):
            "backend returned a body failure for unobserved linear index \(linear)"
        }
    }
}

package func evaluateBackendFailureConformance<let Rank: Int, B: Backend>(
    _ test: BackendFailureConformanceCase,
    _: B,
    fixture: BackendFailureConformanceFixture<B>,
    configuration: BackendConformanceConfiguration,
    rank _: Shape<Rank>.Type = Shape<1>.self,
    settle: @Sendable () async -> Void = settleConformanceWork
) async -> PropertyFailure<Shape<Rank>>? where B.BodyFailure == ConformanceBodyFailure {
    let generator: Generator<Shape<Rank>> = shapeGenerator(
        extents: 1 ... configuration.maximumExtent,
        maximumSize: configuration.maximumShapeSize
    )
    let propertyConfiguration = PropertyConfiguration(
        testCount: Rank == 0 ? 1 : configuration.iterationCount,
        maximumSize: configuration.maximumShapeSize,
        maximumShrinkCount: configuration.maximumShrinkCount,
        seed: configuration.seed.map(PropertySeed.init) ?? .random()
    )

    switch test {
    case .classification:
        return await evaluateProperty(generator, configuration: propertyConfiguration) { shape in
            var executionFailure: ExecutionError<ConformanceBodyFailure, B.BackendFailure>?
            do {
                try await B.parallelFor(shape, with: fixture.context) { _ in }
                executionFailure = nil
            } catch let error as B.Failure {
                executionFailure = B.Errors.classify(error)
            } catch {
                preconditionFailure("typed backend execution threw an unexpected error type")
            }

            guard let executionFailure else {
                throw BackendFailureViolation.returnedSuccess
            }
            switch executionFailure {
            case let .backend(failure):
                if !fixture.matchesFailure(failure) {
                    throw BackendFailureViolation.unexpectedBackendFailure(
                        String(describingForTest: failure)
                    )
                }
            case let .body(failure):
                throw failure
            }
            return true
        }

    case .racedWithBodyFailure:
        return await evaluateProperty(generator, configuration: propertyConfiguration) { shape in
            let state = ConformanceVisitState(count: shape.size)
            let storage = ConformanceWriteStorage(count: shape.size)
            var executionFailure: ExecutionError<ConformanceBodyFailure, B.BackendFailure>?

            do {
                try await B.parallelFor(shape, with: fixture.context) { index throws(ConformanceBodyFailure) in
                    guard let visit = state.begin(index, in: shape) else {
                        return
                    }
                    defer { state.complete(visit) }
                    storage.write(linearIndex: visit)
                    throw ConformanceBodyFailure(linearIndex: visit)
                }
                executionFailure = nil
            } catch let error as B.Failure {
                executionFailure = B.Errors.classify(error)
            } catch {
                preconditionFailure("typed backend execution threw an unexpected error type")
            }

            try await state.finish(storage: storage, settle: settle)
            guard let executionFailure else {
                throw BackendFailureViolation.returnedSuccess
            }
            let visits = state.visits.snapshot()
            if visits.allSatisfy({ $0 == 0 }) {
                throw BackendFailureViolation.noBodyStarted
            }
            switch executionFailure {
            case let .body(failure):
                if !state.visits.contains(failure.linearIndex) {
                    throw BackendFailureViolation.wrongBodyFailure(failure.linearIndex)
                }
            case let .backend(failure):
                if !fixture.matchesFailure(failure) {
                    throw BackendFailureViolation.unexpectedBackendFailure(
                        String(describingForTest: failure)
                    )
                }
            }
            return true
        }

    case .completionBarrier:
        return await evaluateProperty(generator, configuration: propertyConfiguration) { shape in
            let state = ConformanceVisitState(count: shape.size)
            let storage = ConformanceWriteStorage(count: shape.size)
            var executionFailure: ExecutionError<ConformanceBodyFailure, B.BackendFailure>?

            do {
                try await B.parallelFor(shape, with: fixture.context) { index in
                    guard let visit = state.begin(index, in: shape) else {
                        return
                    }
                    storage.write(linearIndex: visit)
                    state.complete(visit)
                }
                executionFailure = nil
            } catch let error as B.Failure {
                executionFailure = B.Errors.classify(error)
            } catch {
                preconditionFailure("typed backend execution threw an unexpected error type")
            }

            try await state.finish(storage: storage, settle: settle)
            guard let executionFailure else {
                throw BackendFailureViolation.returnedSuccess
            }
            let visits = state.visits.snapshot()
            if visits.allSatisfy({ $0 == 0 }) {
                throw BackendFailureViolation.noBodyStarted
            }
            switch executionFailure {
            case let .backend(failure):
                if !fixture.matchesFailure(failure) {
                    throw BackendFailureViolation.unexpectedBackendFailure(
                        String(describingForTest: failure)
                    )
                }
            case let .body(failure):
                throw failure
            }
            return true
        }
    }
}
