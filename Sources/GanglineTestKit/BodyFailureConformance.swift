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

package struct BodyFailureScenario<let Rank: Int>: Sendable {
    package let shape: Shape<Rank>
    package let failureLinearIndex: Int
    package let failureStride: Int

    package func fails(at linear: Int) -> Bool {
        linear >= failureLinearIndex && linear < shape.size && (linear - failureLinearIndex) % failureStride == 0
    }
}

extension BodyFailureScenario: CustomStringConvertible {
    package var description: String {
        "\(shape), failing from linear index \(failureLinearIndex), stride \(failureStride)"
    }
}

/// The body error used by reusable backend conformance checks.
///
/// Select a backend configuration accepting this type when invoking the kit.
public struct ConformanceBodyFailure: Error, Equatable, Sendable {
    public let linearIndex: Int

    public init(linearIndex: Int) {
        self.linearIndex = linearIndex
    }
}

private enum BodyFailureViolation: Error, CustomStringConvertible {
    case returnedSuccess
    case backendFailure(String)
    case wrongBodyFailure(expected: String, actual: Int)
    case failureIndexNotVisited(Int)

    var description: String {
        switch self {
        case .returnedSuccess:
            "backend returned success after a body invocation threw"
        case let .backendFailure(failure):
            "backend misclassified the body failure as backend failure: \(failure)"
        case let .wrongBodyFailure(expected, actual):
            "backend returned body failure \(actual); expected \(expected)"
        case let .failureIndexNotVisited(index):
            "backend reported the body failure without invoking linear index \(index)"
        }
    }
}

package func bodyFailureScenarioGenerator<let Rank: Int>(
    configuration: BackendConformanceConfiguration
) -> Generator<BodyFailureScenario<Rank>> {
    let shapes: Generator<Shape<Rank>> = shapeGenerator(
        extents: 1 ... configuration.maximumExtent,
        maximumSize: configuration.maximumShapeSize
    )
    return shapes.flatMap { shape in
        Generator<Int>.integers(in: 0 ... shape.size - 1).flatMap { first in
            Generator<Int>.integers(in: 0 ... 1).map { multiple in
                BodyFailureScenario(
                    shape: shape, failureLinearIndex: first,
                    failureStride: multiple == 0 ? shape.size : max(1, shape.size / 4)
                )
            }
        }
    }
}

package func evaluateBodyFailureConformance<let Rank: Int, B: Backend>(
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
        let state = ConformanceVisitState(count: scenario.shape.size)
        let storage = ConformanceWriteStorage(count: scenario.shape.size)
        var executionFailure: ExecutionError<ConformanceBodyFailure, B.BackendFailure>?

        do {
            try await B.parallelFor(scenario.shape, with: context) { index throws(ConformanceBodyFailure) in
                guard let visit = state.begin(index, in: scenario.shape) else { return }
                defer { state.complete(visit) }
                storage.write(linearIndex: visit)
                let linear = visit
                if scenario.fails(at: linear) {
                    throw ConformanceBodyFailure(linearIndex: linear)
                }
            }
            executionFailure = nil
        } catch let error as B.Failure {
            executionFailure = B.Errors.classify(error)
        } catch {
            preconditionFailure("typed backend execution threw an unexpected error type")
        }

        try await state.finish(storage: storage, settle: settle)

        guard let executionFailure else {
            throw BodyFailureViolation.returnedSuccess
        }
        switch executionFailure {
        case let .body(failure):
            if !scenario.fails(at: failure.linearIndex) {
                throw BodyFailureViolation.wrongBodyFailure(
                    expected: scenario.description,
                    actual: failure.linearIndex
                )
            }
        case let .backend(failure):
            throw BodyFailureViolation.backendFailure(String(describingForTest: failure))
        }

        if case let .body(failure) = executionFailure, !state.visits.contains(failure.linearIndex) {
            throw BodyFailureViolation.failureIndexNotVisited(failure.linearIndex)
        }
        return true
    }
}

package func checkBodyFailure<B: Backend>(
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
        if let failure = await evaluateBodyFailureConformance(
            rank, backend: backend, context: context, configuration: configuration
        ) {
            recordPropertyFailure(failure, sourceLocation: sourceLocation)
        }
    }
}
