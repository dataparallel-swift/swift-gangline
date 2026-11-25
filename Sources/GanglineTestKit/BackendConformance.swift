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

/// Configuration for generated backend conformance checks.
public struct BackendConformanceConfiguration: Sendable {
    /// Number of generated shapes checked per non-scalar rank by each property.
    /// Scalar checks run once.
    public var iterationCount: Int

    /// Largest extent generated in any dimension.
    public var maximumExtent: Int

    /// Largest number of elements generated in a shape. Must be positive.
    public var maximumShapeSize: Int

    /// Maximum number of shrink candidates evaluated after a failure.
    public var maximumShrinkCount: Int

    /// Reproducible seed, or `nil` to choose a fresh seed for this run.
    public var seed: UInt64?

    /// Creates a backend conformance configuration.
    public init(
        iterationCount: Int = 100,
        maximumExtent: Int = 8,
        maximumShapeSize: Int = 64,
        maximumShrinkCount: Int = 1000,
        seed: UInt64? = nil
    ) {
        precondition(iterationCount > 0, "backend conformance iteration count must be positive")
        precondition(maximumExtent > 0, "backend conformance maximum extent must be positive")
        precondition(
            maximumShapeSize >= 1,
            "backend conformance maximum shape size must be positive"
        )
        precondition(maximumShrinkCount >= 0, "backend conformance shrink count must be non-negative")
        self.iterationCount = iterationCount
        self.maximumExtent = maximumExtent
        self.maximumShapeSize = maximumShapeSize
        self.maximumShrinkCount = maximumShrinkCount
        self.seed = seed
    }

    /// A higher-iteration configuration with domains up to 256 elements,
    /// intended for sanitiser and soak tests.
    public static func stress(
        iterationCount: Int = 1000,
        seed: UInt64? = nil
    ) -> Self {
        Self(iterationCount: iterationCount, maximumExtent: 16, maximumShapeSize: 256, seed: seed)
    }
}

/// A reusable semantic check for a `Backend` implementation.
public enum BackendConformanceCase: String, CaseIterable, Sendable {
    /// Successful execution visits every in-range index exactly once.
    ///
    /// This check covers scalar shapes and generated rank-one through rank-three
    /// shapes, including empty and multidimensional domains.
    case exactVisits

    /// A body failure retains its origin and no index is invoked more than once.
    ///
    /// Exercises ranks zero through three, with single and multiple failing
    /// indexes. Work that has not started when the failure occurs may be omitted.
    case bodyFailure

    /// Return and throw paths wait for started bodies and publish their writes.
    case completionBarrier

    /// Runs this conformance check against a backend and context.
    public func check<B: Backend>(
        _ backend: B,
        context: B.Context = B.defaultContext,
        configuration: BackendConformanceConfiguration = BackendConformanceConfiguration(),
        sourceLocation: SourceLocation = #_sourceLocation
    ) async where B.BodyFailure == ConformanceBodyFailure {
        await _check(backend, context: context, configuration: configuration, sourceLocation: sourceLocation)
    }

    private func _check<B: Backend>(
        _ backend: B,
        context: B.Context,
        configuration: BackendConformanceConfiguration,
        sourceLocation: SourceLocation
    ) async where B.BodyFailure == ConformanceBodyFailure {
        switch self {
        case .exactVisits:
            await checkExactVisits(
                backend,
                context: context,
                configuration: configuration,
                sourceLocation: sourceLocation
            )
        case .bodyFailure:
            await checkBodyFailure(
                backend,
                context: context,
                configuration: configuration,
                sourceLocation: sourceLocation
            )
        case .completionBarrier:
            await checkCompletionBarrier(
                backend,
                context: context,
                configuration: configuration,
                sourceLocation: sourceLocation
            )
        }
    }

    /// Runs the check with a synchronous backend's asynchronous bridge.
    public func check<B: SynchronousBackend>(
        _ backend: B,
        context: B.Context = B.defaultContext,
        configuration: BackendConformanceConfiguration = BackendConformanceConfiguration(),
        sourceLocation: SourceLocation = #_sourceLocation
    ) async where B.BodyFailure == ConformanceBodyFailure {
        await _check(backend, context: context, configuration: configuration, sourceLocation: sourceLocation)
    }
}

extension BackendConformanceCase: CustomTestStringConvertible {
    public var testDescription: String {
        switch self {
        case .exactVisits:
            "visits every index exactly once"
        case .bodyFailure:
            "preserves body-failure semantics"
        case .completionBarrier:
            "completes started bodies and publishes their writes"
        }
    }
}

/// A backend context configured to originate a known backend failure.
///
/// The fixture is explicit because the generic `Backend` protocol provides no
/// operation that can force an implementation-specific failure. For race and
/// completion-barrier checks, configure the backend to start body work before
/// it reports the backend failure.
public struct BackendFailureConformanceFixture<B: Backend> {
    /// Context that causes the backend failure under test.
    public let context: B.Context

    package let matchesFailure: (B.BackendFailure) -> Bool

    /// Creates a fixture with a predicate that recognises the expected failure.
    public init(
        context: B.Context,
        matchesFailure: @escaping (B.BackendFailure) -> Bool
    ) {
        self.context = context
        self.matchesFailure = matchesFailure
    }

    /// Creates a fixture for an equatable backend failure.
    public init(
        context: B.Context,
        expectedFailure: B.BackendFailure
    ) where B.BackendFailure: Equatable {
        self.init(context: context) { $0 == expectedFailure }
    }
}

/// An opt-in semantic check for a backend capable of originating failures.
///
/// Use these in addition to ``BackendConformanceCase`` when a backend has a
/// context or test mode that can reliably induce a backend failure.
public enum BackendFailureConformanceCase: String, CaseIterable, Sendable {
    /// A failure originating outside the body is reported as `.backend`.
    case classification

    /// A race between body and backend failures preserves the selected origin.
    case racedWithBodyFailure

    /// A backend failure waits for started bodies and publishes their writes.
    case completionBarrier

    /// Runs this conformance check with a failure-inducing fixture.
    public func check<B: Backend>(
        _ backend: B,
        fixture: BackendFailureConformanceFixture<B>,
        configuration: BackendConformanceConfiguration = BackendConformanceConfiguration(),
        sourceLocation: SourceLocation = #_sourceLocation
    ) async where B.BodyFailure == ConformanceBodyFailure {
        await checkRank(Shape<0>.self)
        await checkRank(Shape<1>.self)
        await checkRank(Shape<2>.self)
        await checkRank(Shape<3>.self)

        func checkRank<let Rank: Int>(_ rank: Shape<Rank>.Type) async {
            if let failure = await evaluateBackendFailureConformance(
                self,
                backend,
                fixture: fixture,
                configuration: configuration,
                rank: rank
            ) {
                recordPropertyFailure(failure, sourceLocation: sourceLocation)
            }
        }
    }
}

extension BackendFailureConformanceCase: CustomTestStringConvertible {
    public var testDescription: String {
        switch self {
        case .classification:
            "classifies a backend failure"
        case .racedWithBodyFailure:
            "preserves the selected failure origin"
        case .completionBarrier:
            "completes started bodies before a backend failure returns"
        }
    }
}

private enum ExactVisitFailure: Error, CustomStringConvertible {
    case outOfRange
    case duplicate
    case missing(expected: [UInt64], actual: [UInt64])

    var description: String {
        switch self {
        case .outOfRange:
            "backend invoked the body with an out-of-range index"
        case .duplicate:
            "backend invoked the body more than once for an index"
        case let .missing(expected, actual):
            "backend visit mask \(actual) did not match expected mask \(expected)"
        }
    }
}

private func checkExactVisits<B: Backend>(
    _ backend: B,
    context: B.Context,
    configuration: BackendConformanceConfiguration,
    sourceLocation: SourceLocation
) async where B.BodyFailure == ConformanceBodyFailure {
    guard await checkExactVisitsRank(
        Shape<0>.self,
        backend: backend,
        context: context,
        configuration: configuration,
        sourceLocation: sourceLocation
    ), await checkExactVisitsRank(
        Shape<1>.self,
        backend: backend,
        context: context,
        configuration: configuration,
        sourceLocation: sourceLocation
    ), await checkExactVisitsRank(
        Shape<2>.self,
        backend: backend,
        context: context,
        configuration: configuration,
        sourceLocation: sourceLocation
    ) else { return }
    await checkExactVisitsRank(
        Shape<3>.self,
        backend: backend,
        context: context,
        configuration: configuration,
        sourceLocation: sourceLocation
    )
}

@discardableResult
private func checkExactVisitsRank<let Rank: Int, B: Backend>(
    _: Shape<Rank>.Type,
    backend: B,
    context: B.Context,
    configuration: BackendConformanceConfiguration,
    sourceLocation: SourceLocation
) async -> Bool where B.BodyFailure == ConformanceBodyFailure {
    if let failure = await evaluateExactVisitConformance(
        Shape<Rank>.self,
        backend: backend,
        context: context,
        configuration: configuration
    ) {
        recordPropertyFailure(failure, sourceLocation: sourceLocation)
        return false
    }
    return true
}

package func evaluateExactVisitConformance<B: Backend>(
    _ backend: B,
    context: B.Context,
    configuration: BackendConformanceConfiguration
) async -> PropertyFailure<Shape<2>>? where B.BodyFailure == ConformanceBodyFailure {
    await evaluateExactVisitConformance(
        Shape<2>.self,
        backend: backend,
        context: context,
        configuration: configuration
    )
}

private func evaluateExactVisitConformance<let Rank: Int, B: Backend>(
    _: Shape<Rank>.Type,
    backend _: B,
    context: B.Context,
    configuration: BackendConformanceConfiguration
) async -> PropertyFailure<Shape<Rank>>? where B.BodyFailure == ConformanceBodyFailure {
    let generator: Generator<Shape<Rank>> = shapeGenerator(
        extents: 0 ... configuration.maximumExtent,
        maximumSize: configuration.maximumShapeSize
    )
    let propertyConfiguration = PropertyConfiguration(
        testCount: Rank == 0 ? 1 : configuration.iterationCount,
        maximumSize: configuration.maximumShapeSize,
        maximumShrinkCount: configuration.maximumShrinkCount,
        seed: configuration.seed.map(PropertySeed.init) ?? .random()
    )

    return await evaluateProperty(
        generator,
        configuration: propertyConfiguration
    ) { shape in
        let visits = ConformanceBitSet(count: shape.size)
        let observedDuplicate = Atomic(false)
        let observedOutOfRange = Atomic(false)

        try await B.parallelFor(shape, with: context) { index in
            guard shape.contains(index) else {
                observedOutOfRange.store(true, ordering: .relaxed)
                return
            }
            if visits.insert(shape.linearize(index)) {
                observedDuplicate.store(true, ordering: .relaxed)
            }
        }

        if observedOutOfRange.load(ordering: .relaxed) {
            throw ExactVisitFailure.outOfRange
        }
        if observedDuplicate.load(ordering: .relaxed) {
            throw ExactVisitFailure.duplicate
        }

        let expected = expectedVisitMask(count: shape.size)
        let actual = visits.snapshot()
        if actual != expected {
            throw ExactVisitFailure.missing(expected: expected, actual: actual)
        }
        return true
    }
}

package func expectedVisitMask(count: Int) -> [UInt64] {
    var words = [UInt64](repeating: .max, count: count / 64)
    if count % 64 != 0 {
        words.append((UInt64(1) << (count % 64)) - 1)
    }
    return words
}
