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

package struct BodyFailureScenario<let Rank: Int>: Sendable {
    package let shape: Shape<Rank>
    package let failureLinearIndex: Int
}

extension BodyFailureScenario: CustomStringConvertible {
    package var description: String {
        "\(shape), failing at linear index \(failureLinearIndex)"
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
    case outOfRange
    case duplicate
    case backendFailure(String)
    case wrongBodyFailure(expected: Int, actual: Int)
    case failureIndexNotVisited(Int)

    var description: String {
        switch self {
        case .returnedSuccess:
            "backend returned success after a body invocation threw"
        case .outOfRange:
            "backend invoked the body with an out-of-range index after a failure"
        case .duplicate:
            "backend invoked a body more than once during a failing execution"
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
        Generator<Int>.integers(in: 0 ... shape.size - 1).map {
            BodyFailureScenario(shape: shape, failureLinearIndex: $0)
        }
    }
}

package func evaluateBodyFailureConformance<B: Backend>(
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
        let visits = Atomic(UInt64(0))
        let observedDuplicate = Atomic(false)
        let observedOutOfRange = Atomic(false)
        var executionFailure: ExecutionError<ConformanceBodyFailure, B.BackendFailure>?

        do {
            try await B.parallelFor(scenario.shape, with: context) { index throws(ConformanceBodyFailure) in
                guard scenario.shape.contains(index) else {
                    observedOutOfRange.store(true, ordering: .relaxed)
                    return
                }

                let linear = scenario.shape.linearize(index)
                let mask = UInt64(1) << linear
                let previous = visits.bitwiseOr(mask, ordering: .relaxed).oldValue
                if previous & mask != 0 {
                    observedDuplicate.store(true, ordering: .relaxed)
                }
                if linear == scenario.failureLinearIndex {
                    throw ConformanceBodyFailure(linearIndex: linear)
                }
            }
            executionFailure = nil
        } catch let error as B.Failure {
            executionFailure = B.Errors.classify(error)
        } catch {
            preconditionFailure("typed backend execution threw an unexpected error type")
        }

        if observedOutOfRange.load(ordering: .relaxed) {
            throw BodyFailureViolation.outOfRange
        }
        if observedDuplicate.load(ordering: .relaxed) {
            throw BodyFailureViolation.duplicate
        }

        guard let executionFailure else {
            throw BodyFailureViolation.returnedSuccess
        }
        switch executionFailure {
        case let .body(failure):
            if failure.linearIndex != scenario.failureLinearIndex {
                throw BodyFailureViolation.wrongBodyFailure(
                    expected: scenario.failureLinearIndex,
                    actual: failure.linearIndex
                )
            }
        case let .backend(failure):
            throw BodyFailureViolation.backendFailure(String(describingForTest: failure))
        }

        let failureMask = UInt64(1) << scenario.failureLinearIndex
        if visits.load(ordering: .relaxed) & failureMask == 0 {
            throw BodyFailureViolation.failureIndexNotVisited(scenario.failureLinearIndex)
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
    if let failure = await evaluateBodyFailureConformance(
        backend,
        context: context,
        configuration: configuration
    ) {
        recordPropertyFailure(failure, sourceLocation: sourceLocation)
    }
}
