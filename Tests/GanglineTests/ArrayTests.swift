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
import GanglineMulticore
import GanglineSequential
import Synchronization
import Testing

private enum SourceFailure: Error, Equatable, Sendable {
    case stopped(Int)
}

private enum ArrayBackendFailure: Error, Equatable, Sendable {
    case unavailable
}

private struct ArrayFailingContext: Sendable {
    let shouldFail: Bool
}

private struct ArrayFailingBackend<P: ExecutionErrorPolicy>: Backend where P.BackendFailure == ArrayBackendFailure {
    typealias Errors = P

    typealias Context = ArrayFailingContext

    static var defaultContext: Context {
        Context(shouldFail: true)
    }

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(P.Failure) {
        if context.shouldFail {
            throw P.backend(.unavailable)
        }
        for linear in 0 ..< shape.size {
            do {
                try body(shape.delinearize(linear))
            } catch {
                throw P.body(error)
            }
        }
    }
}

private extension AsynchronousBackend {
    static func failing<E: Error>() -> ArrayFailingBackend<CombinedErrors<E, ArrayBackendFailure>> where Self == ArrayFailingBackend<CombinedErrors<E, ArrayBackendFailure>> {
        ArrayFailingBackend()
    }

    static func failing() -> ArrayFailingBackend<BackendErrors<ArrayBackendFailure>> where Self == ArrayFailingBackend<BackendErrors<ArrayBackendFailure>> {
        ArrayFailingBackend()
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

private struct ArrayPartiallyFailingBackend<P: ExecutionErrorPolicy>: Backend where P.BackendFailure == ArrayBackendFailure {
    typealias Errors = P

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(P.Failure) {
        let completedCount = min(shape.size, max(1, shape.size / 2))
        if let bodyFailure = await runArrayBodiesConcurrently(shape, count: completedCount, body) {
            throw P.body(bodyFailure)
        }
        throw P.backend(.unavailable)
    }
}

private struct ArrayUnexpectedBackend<E: Error>: Backend {
    typealias Errors = BodyErrors<E>

    static func parallelFor<let Rank: Int>(
        _: Shape<Rank>,
        with _: borrowing Void,
        _: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(E) {
        preconditionFailure("empty Array materialization must not launch the backend")
    }
}

private struct BitwiseValue: BitwiseCopyable, Equatable, Sendable {
    let value: Int
}

private enum ArraySynchronousContext: Equatable, Sendable {
    case complete
    case reject
    case partial
}

private struct ArraySynchronousBackend<P: ExecutionErrorPolicy>: SynchronousBackend
    where P.BackendFailure == ArrayBackendFailure
{
    typealias Errors = P
    static var defaultContext: ArraySynchronousContext {
        .complete
    }

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing ArraySynchronousContext,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) throws(P.Failure) {
        if context == .reject {
            throw P.backend(.unavailable)
        }
        for offset in (0 ..< shape.size).reversed() {
            if context == .partial, offset.isMultiple(of: 2) {
                continue
            }
            do { try body(shape.delinearize(offset)) }
            catch { throw P.body(error) }
        }
        if context == .partial {
            throw P.backend(.unavailable)
        }
    }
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
    @Test(arguments: [0, 1, 7, 64])
    func synchronousInitOwnsOutOfOrderElements(_ count: Int) throws {
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape(count)) { TrackedElement($0[0], lifetime: lifetime) }
        var values: [TrackedElement]? = try Array(
            source, using: ArraySynchronousBackend<BackendErrors<ArrayBackendFailure>>()
        )

        #expect(values?.map(\.value) == Array(0 ..< count))
        withExtendedLifetime(values) {
            #expect(lifetime.constructions.load(ordering: .relaxed) == count)
            #expect(lifetime.destructions.load(ordering: .relaxed) == 0)
        }
        values = nil
        #expect(lifetime.destructions.load(ordering: .relaxed) == count)
    }

    @Test(arguments: [1, 2, 7, 64])
    func synchronousInitDestroysSparseSlotsOnBackendFailure(_ count: Int) {
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape(count)) { TrackedElement($0[0], lifetime: lifetime) }

        #expect(throws: ArrayBackendFailure.unavailable) {
            _ = try Array(source, using: ArraySynchronousBackend<BackendErrors<ArrayBackendFailure>>(), with: .partial)
        }

        #expect(lifetime.constructions.load(ordering: .relaxed) == count / 2)
        #expect(lifetime.destructions.load(ordering: .relaxed) == count / 2)
    }

    @Test func synchronousInitDestroysNonprefixSlotsOnBodyFailure() {
        let count = 64
        let stoppedAt = 17
        let lifetime = LifetimeState()
        let source = Pull<1, SourceFailure, TrackedElement>(shape: Shape(count)) {
            index throws(SourceFailure) in
            if index[0] == stoppedAt {
                throw .stopped(stoppedAt)
            }
            return TrackedElement(index[0], lifetime: lifetime)
        }

        #expect(throws: ExecutionError<SourceFailure, ArrayBackendFailure>.body(.stopped(stoppedAt))) {
            _ = try Array(source, using: ArraySynchronousBackend<CombinedErrors<SourceFailure, ArrayBackendFailure>>())
        }

        #expect(lifetime.constructions.load(ordering: .relaxed) == count - stoppedAt - 1)
        #expect(lifetime.destructions.load(ordering: .relaxed) == count - stoppedAt - 1)
    }

    @Test func synchronousBitwiseInitPreservesPartialBackendFailure() {
        let source = Pull(shape: Shape(7)) { BitwiseValue(value: $0[0]) }

        #expect(throws: ArrayBackendFailure.unavailable) {
            _ = try Array(source, using: ArraySynchronousBackend<BackendErrors<ArrayBackendFailure>>(), with: .partial)
        }
    }

    @Test func synchronousEmptyInitSkipsBackendForBothPaths() throws {
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape(0)) { TrackedElement($0[0], lifetime: lifetime) }
        let bitwise = Pull(shape: Shape(0)) { BitwiseValue(value: $0[0]) }
        let backend = ArraySynchronousBackend<BackendErrors<ArrayBackendFailure>>()

        #expect(try Array(source, using: backend, with: .reject).isEmpty)
        #expect(try Array(bitwise, using: backend, with: .reject).isEmpty)
        #expect(lifetime.constructions.load(ordering: .relaxed) == 0)
        #expect(lifetime.destructions.load(ordering: .relaxed) == 0)
    }

    @Test func synchronousLaunchFailureDoesNotProduceElements() {
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape(7)) { TrackedElement($0[0], lifetime: lifetime) }

        #expect(throws: ArrayBackendFailure.unavailable) {
            _ = try Array(source, using: ArraySynchronousBackend<BackendErrors<ArrayBackendFailure>>(), with: .reject)
        }
        #expect(lifetime.constructions.load(ordering: .relaxed) == 0)
        #expect(lifetime.destructions.load(ordering: .relaxed) == 0)
    }

    @Test func initFromPullMaterializesInRowMajorOrder() {
        let pull = Pull(shape: Shape(2, 3)) { ix in
            ix[0] * 10 + ix[1]
        }

        let values = Array(pull, using: .sequential())
        #expect(values == [0, 1, 2, 10, 11, 12])
    }

    @Test func initUsesExplicitBackendContext() async throws {
        let source = Pull(from: [1, 2, 3])

        let values = try await Array(
            source,
            using: .failing(),
            with: ArrayFailingContext(shouldFail: false)
        )

        #expect(values == [1, 2, 3])
    }

    @Test func nontrivialInitUsesExplicitBackendContext() async throws {
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape(2)) { index in
            TrackedElement(index[0], lifetime: lifetime)
        }

        var values: [TrackedElement]? = try await Array(
            source,
            using: .failing(),
            with: ArrayFailingContext(shouldFail: false)
        )

        #expect(values?.map(\.value) == [0, 1])
        withExtendedLifetime(values) {
            #expect(lifetime.constructions.load(ordering: .relaxed) == 2)
            #expect(lifetime.destructions.load(ordering: .relaxed) == 0)
        }
        values = nil
        #expect(lifetime.destructions.load(ordering: .relaxed) == 2)
    }

    @Test func initMaterializesCustomBitwiseCopyableElements() {
        let source = Pull(shape: Shape(3)) { BitwiseValue(value: $0[0] * 10) }

        let values = Array(source, using: .sequential())

        #expect(values == [BitwiseValue(value: 0), BitwiseValue(value: 10), BitwiseValue(value: 20)])
    }

    @Test func initEmptySourceSkipsScratchAndBackendForBothPaths() async {
        let bitwise = Pull(shape: Shape(0)) { _ in 42 }
        let lifetime = LifetimeState()
        let nontrivial = Pull(shape: Shape(0)) { index in
            TrackedElement(index[0], lifetime: lifetime)
        }

        let bitwiseValues = await Array(bitwise, using: ArrayUnexpectedBackend())
        let nontrivialValues = await Array(nontrivial, using: ArrayUnexpectedBackend())

        #expect(bitwiseValues.isEmpty)
        #expect(nontrivialValues.isEmpty)
        #expect(lifetime.constructions.load(ordering: .relaxed) == 0)
        #expect(lifetime.destructions.load(ordering: .relaxed) == 0)
    }

    @Test func initFromPullPropagatesTypedSourceFailure() {
        let source = Pull<1, SourceFailure, Int>(shape: Shape(3)) { (ix: Index<1>) throws(SourceFailure) -> Int in
            if ix[0] == 1 {
                throw SourceFailure.stopped(ix[0])
            }
            return ix[0]
        }

        #expect(throws: SourceFailure.stopped(1)) {
            let _: [Int] = try Array(source, using: .sequential())
        }
    }

    @Test func initFromNonthrowingPullExposesOnlyBackendFailure() async {
        let source = Pull(shape: Shape(1)) { _ in 42 }

        await #expect(throws: ArrayBackendFailure.unavailable) {
            let _: [Int] = try await Array(source, using: .failing())
        }
    }

    @Test func initPreservesBothFailureChannelsWhenBothCanFail() async {
        let source = Pull<1, SourceFailure, Int>(shape: Shape(1)) { _ in 42 }

        await #expect(throws: ExecutionError<SourceFailure, ArrayBackendFailure>.backend(.unavailable)) {
            let _: [Int] = try await Array(source, using: .failing())
        }
    }

    @Test func initMovesNontrivialElementsIntoArrayStorage() {
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape(3)) { index in
            TrackedElement(index[0], lifetime: lifetime)
        }

        var values: [TrackedElement]? = Array(source, using: .sequential())

        #expect(values?.map(\.value) == [0, 1, 2])
        withExtendedLifetime(values) {
            #expect(lifetime.constructions.load(ordering: .relaxed) == 3)
            #expect(lifetime.destructions.load(ordering: .relaxed) == 0)
        }
        values = nil
        #expect(lifetime.destructions.load(ordering: .relaxed) == 3)
    }

    @Test func initDestroysInitializedElementsAfterFailure() {
        let lifetime = LifetimeState()
        let source = Pull<1, SourceFailure, TrackedElement>(shape: Shape(4)) {
            (index: Index<1>) throws(SourceFailure) -> TrackedElement in
            if index[0] == 2 {
                throw .stopped(index[0])
            }
            return TrackedElement(index[0], lifetime: lifetime)
        }

        #expect(throws: SourceFailure.stopped(2)) {
            let _: [TrackedElement] = try Array(source, using: .sequential())
        }

        #expect(lifetime.constructions.load(ordering: .relaxed) == 2)
        #expect(lifetime.destructions.load(ordering: .relaxed) == 2)
    }

    @Test(arguments: [0, 1, 2, 67], [1, 3, 8])
    func concurrentInitMovesAndDestroysEveryNontrivialElementExactlyOnce(count: Int, tasks: Int) async {
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape(count)) { index in
            TrackedElement(index[0], lifetime: lifetime)
        }

        var values: [TrackedElement]? = await Array(
            source, using: .parallel(), with: MulticoreContext(maximumTaskCount: tasks)
        )

        #expect(values?.map(\.value) == Array(0 ..< count))
        withExtendedLifetime(values) {
            #expect(lifetime.constructions.load(ordering: .relaxed) == count)
            #expect(lifetime.destructions.load(ordering: .relaxed) == 0)
        }
        values = nil
        #expect(lifetime.destructions.load(ordering: .relaxed) == count)
    }

    @Test(arguments: [1, 3, 8])
    func concurrentInitCleansUpEveryElementCreatedBeforeBodyFailure(tasks: Int) async {
        let count = 67
        // Failure is inside the first chunk, leaving both initialized and
        // untouched slots there. Other chunks must finish before cleanup.
        let stoppedAt = 3
        let lifetime = LifetimeState()
        let source = Pull<1, SourceFailure, TrackedElement>(shape: Shape(count)) {
            (index: Index<1>) throws(SourceFailure) -> TrackedElement in
            if index[0] == stoppedAt {
                throw .stopped(index[0])
            }
            return TrackedElement(index[0], lifetime: lifetime)
        }

        await #expect(throws: SourceFailure.stopped(stoppedAt)) {
            let _: [TrackedElement] = try await Array(
                source, using: .parallel(), with: MulticoreContext(maximumTaskCount: tasks)
            )
        }

        let constructions = lifetime.constructions.load(ordering: .relaxed)
        let firstChunkCount = count / tasks + (count % tasks > 0 ? 1 : 0)
        #expect(constructions == stoppedAt + count - firstChunkCount)
        #expect(lifetime.destructions.load(ordering: .relaxed) == constructions)
    }

    @Test func concurrentInitCleansUpPartialProgressBeforeBackendFailure() async {
        let count = 64
        let lifetime = LifetimeState()
        let source = Pull(shape: Shape(count)) { index in
            TrackedElement(index[0], lifetime: lifetime)
        }

        await #expect(throws: ArrayBackendFailure.unavailable) {
            let _: [TrackedElement] = try await Array(source, using: ArrayPartiallyFailingBackend<BackendErrors<ArrayBackendFailure>>())
        }

        let constructions = lifetime.constructions.load(ordering: .relaxed)
        #expect(constructions == count / 2)
        #expect(lifetime.destructions.load(ordering: .relaxed) == constructions)
    }
}
