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
import GanglineSequential
import Synchronization
import Testing

private enum SourceFailure: Error, Equatable, Sendable {
    case stopped(Int)
}

private enum ArrayBackendFailure: Error, Equatable, Sendable {
    case unavailable
}

private enum ArrayFailingBackend: Backend {
    typealias Failure = ArrayBackendFailure

    struct Context: Sendable {
        let shouldFail: Bool
    }

    static let defaultContext = Context(shouldFail: true)

    static func parallelFor<let Rank: Int, BodyFailure: Error>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, ArrayBackendFailure>) {
        if context.shouldFail {
            throw .backend(.unavailable)
        }
        for linear in 0 ..< shape.size {
            do {
                try body(shape.delinearize(linear))
            } catch {
                throw .body(error)
            }
        }
    }
}

private func runArrayBodiesConcurrently<let Rank: Int, BodyFailure: Error>(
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
                } catch let error as BodyFailure {
                    // Swift 6.2 erases a caught typed error to `any Error`.
                    return error
                } catch {
                    preconditionFailure("typed body threw an unexpected error type")
                }
            }
        }

        var firstFailure: BodyFailure?
        for await failure in group {
            if firstFailure == nil, let failure {
                firstFailure = failure
            }
        }
        return firstFailure
    }
}

private enum ArrayTaskGroupBackend: Backend {
    typealias Failure = Never

    static func parallelFor<let Rank: Int, BodyFailure: Error>(
        _ shape: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, Never>) {
        if let bodyFailure = await runArrayBodiesConcurrently(shape, count: shape.size, body) {
            throw .body(bodyFailure)
        }
    }
}

private enum ArrayPartiallyFailingBackend: Backend {
    typealias Failure = ArrayBackendFailure

    static func parallelFor<let Rank: Int, BodyFailure: Error>(
        _ shape: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, ArrayBackendFailure>) {
        let completedCount = min(shape.size, max(1, shape.size / 2))
        if let bodyFailure = await runArrayBodiesConcurrently(shape, count: completedCount, body) {
            throw .body(bodyFailure)
        }
        throw .backend(.unavailable)
    }
}

private enum ArrayUnexpectedBackend: Backend {
    typealias Failure = Never

    static func parallelFor<let Rank: Int, BodyFailure: Error>(
        _: Shape<Rank>,
        with _: borrowing Void,
        _: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, Never>) {
        preconditionFailure("empty Array materialization must not launch the backend")
    }
}

private struct BitwiseValue: BitwiseCopyable, Equatable, Sendable {
    let value: Int
}

/// Uses atomics because Linux TSan does not reliably recognize
/// `Synchronization.Mutex` as synchronization in test bookkeeping.
private final class LifetimeState: Sendable {
    let constructions = Atomic(0)
    let destructions = Atomic(0)
}

private final class TrackedElement: @unchecked Sendable {
    let value: Int
    let lifetime: LifetimeState

    init(_ value: Int, lifetime: LifetimeState) {
        self.value = value
        self.lifetime = lifetime
        lifetime.constructions.wrappingAdd(1, ordering: .relaxed)
    }

    deinit {
        lifetime.destructions.wrappingAdd(1, ordering: .relaxed)
    }
}

@Suite("Array materialization")
struct ArrayTests {
    @Test func initFromPullMaterializesInRowMajorOrder() async {
        let pull = Pull(shape: Shape<2>([2, 3])) { ix in
            ix[0] * 10 + ix[1]
        }

        let values = await Array(pull, using: Seq.self)
        #expect(values == [0, 1, 2, 10, 11, 12])
    }

    @Test func initUsesExplicitBackendContext() async throws {
        let source = Pull(from: [1, 2, 3])

        let values = try await Array(
            source,
            using: ArrayFailingBackend.self,
            with: ArrayFailingBackend.Context(shouldFail: false)
        )

        #expect(values == [1, 2, 3])
    }

    @Test func nontrivialInitUsesExplicitBackendContext() async throws {
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape([2])) { index in
            TrackedElement(index[0], lifetime: lifetime)
        }

        var values: [TrackedElement]? = try await Array(
            source,
            using: ArrayFailingBackend.self,
            with: ArrayFailingBackend.Context(shouldFail: false)
        )

        #expect(values?.map(\.value) == [0, 1])
        withExtendedLifetime(values) {
            #expect(lifetime.constructions.load(ordering: .relaxed) == 2)
            #expect(lifetime.destructions.load(ordering: .relaxed) == 0)
        }
        values = nil
        #expect(lifetime.destructions.load(ordering: .relaxed) == 2)
    }

    @Test func initMaterializesCustomBitwiseCopyableElements() async {
        let source = Pull(shape: Shape([3])) { BitwiseValue(value: $0[0] * 10) }

        let values = await Array(source, using: Seq.self)

        #expect(values == [BitwiseValue(value: 0), BitwiseValue(value: 10), BitwiseValue(value: 20)])
    }

    @Test func initEmptySourceSkipsScratchAndBackendForBothPaths() async {
        let bitwise = Pull(shape: Shape<1>([0])) { _ in 42 }
        let lifetime = LifetimeState()
        let nontrivial = Pull(shape: Shape<1>([0])) { index in
            TrackedElement(index[0], lifetime: lifetime)
        }

        let bitwiseValues = await Array(bitwise, using: ArrayUnexpectedBackend.self)
        let nontrivialValues = await Array(nontrivial, using: ArrayUnexpectedBackend.self)

        #expect(bitwiseValues.isEmpty)
        #expect(nontrivialValues.isEmpty)
        #expect(lifetime.constructions.load(ordering: .relaxed) == 0)
        #expect(lifetime.destructions.load(ordering: .relaxed) == 0)
    }

    @Test func initFromPullPropagatesTypedSourceFailure() async {
        let source = Pull<1, SourceFailure, Int>(shape: Shape([3])) { (ix: Index<1>) throws(SourceFailure) -> Int in
            if ix[0] == 1 {
                throw SourceFailure.stopped(ix[0])
            }
            return ix[0]
        }

        await #expect(throws: SourceFailure.stopped(1)) {
            let _: [Int] = try await Array(source, using: Seq.self)
        }
    }

    @Test func initFromNonthrowingPullExposesOnlyBackendFailure() async {
        let source = Pull(shape: Shape([1])) { _ in 42 }

        await #expect(throws: ArrayBackendFailure.unavailable) {
            let _: [Int] = try await Array(source, using: ArrayFailingBackend.self)
        }
    }

    @Test func initPreservesBothFailureChannelsWhenBothCanFail() async {
        let source = Pull<1, SourceFailure, Int>(shape: Shape([1])) { _ in 42 }

        await #expect(throws: ExecutionError<SourceFailure, ArrayBackendFailure>.backend(.unavailable)) {
            let _: [Int] = try await Array(source, using: ArrayFailingBackend.self)
        }
    }

    @Test func initMovesNontrivialElementsIntoArrayStorage() async {
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape<1>([3])) { index in
            TrackedElement(index[0], lifetime: lifetime)
        }

        var values: [TrackedElement]? = await Array(source, using: Seq.self)

        #expect(values?.map(\.value) == [0, 1, 2])
        withExtendedLifetime(values) {
            #expect(lifetime.constructions.load(ordering: .relaxed) == 3)
            #expect(lifetime.destructions.load(ordering: .relaxed) == 0)
        }
        values = nil
        #expect(lifetime.destructions.load(ordering: .relaxed) == 3)
    }

    @Test func initDestroysInitializedElementsAfterFailure() async {
        let lifetime = LifetimeState()
        let source = Pull<1, SourceFailure, TrackedElement>(shape: Shape([4])) {
            (index: Index<1>) throws(SourceFailure) -> TrackedElement in
            if index[0] == 2 {
                throw .stopped(index[0])
            }
            return TrackedElement(index[0], lifetime: lifetime)
        }

        await #expect(throws: SourceFailure.stopped(2)) {
            let _: [TrackedElement] = try await Array(source, using: Seq.self)
        }

        #expect(lifetime.constructions.load(ordering: .relaxed) == 2)
        #expect(lifetime.destructions.load(ordering: .relaxed) == 2)
    }

    @Test func concurrentInitMovesAndDestroysEveryNontrivialElementExactlyOnce() async {
        let count = 64
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape<1>([count])) { index in
            TrackedElement(index[0], lifetime: lifetime)
        }

        var values: [TrackedElement]? = await Array(source, using: ArrayTaskGroupBackend.self)

        #expect(values?.map(\.value) == Array(0 ..< count))
        withExtendedLifetime(values) {
            #expect(lifetime.constructions.load(ordering: .relaxed) == count)
            #expect(lifetime.destructions.load(ordering: .relaxed) == 0)
        }
        values = nil
        #expect(lifetime.destructions.load(ordering: .relaxed) == count)
    }

    @Test func concurrentInitCleansUpEveryElementCreatedBeforeBodyFailure() async {
        let count = 64
        let stoppedAt = 17
        let lifetime = LifetimeState()
        let source = Pull<1, SourceFailure, TrackedElement>(shape: Shape([count])) {
            (index: Index<1>) throws(SourceFailure) -> TrackedElement in
            if index[0] == stoppedAt {
                throw .stopped(index[0])
            }
            return TrackedElement(index[0], lifetime: lifetime)
        }

        await #expect(throws: SourceFailure.stopped(stoppedAt)) {
            let _: [TrackedElement] = try await Array(source, using: ArrayTaskGroupBackend.self)
        }

        let constructions = lifetime.constructions.load(ordering: .relaxed)
        #expect(constructions == count - 1)
        #expect(lifetime.destructions.load(ordering: .relaxed) == constructions)
    }

    @Test func concurrentInitCleansUpPartialProgressBeforeBackendFailure() async {
        let count = 64
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape<1>([count])) { index in
            TrackedElement(index[0], lifetime: lifetime)
        }

        await #expect(throws: ArrayBackendFailure.unavailable) {
            let _: [TrackedElement] = try await Array(source, using: ArrayPartiallyFailingBackend.self)
        }

        let constructions = lifetime.constructions.load(ordering: .relaxed)
        #expect(constructions == count / 2)
        #expect(lifetime.destructions.load(ordering: .relaxed) == constructions)
    }
}
