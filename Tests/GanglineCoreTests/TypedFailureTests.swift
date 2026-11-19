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
import GanglineTestKit
import Synchronization
import Testing

private enum SourceFailure: Error, Equatable, Sendable {
    case stopped(Int)
}

private enum TestLaunchFailure: Error, Equatable, Sendable {
    case unavailable
}

private typealias TestBackend<E: Error> = ReferenceSequentialBackend<E>
private typealias FallibleTestBackend = FailingBackend<CombinedErrors<SourceFailure, TestLaunchFailure>>

private struct FailingContext: Sendable {
    let shouldFail: Bool
}

private struct FailingBackend<P: ExecutionErrorPolicy>: Backend where P.BackendFailure == TestLaunchFailure {
    typealias Errors = P

    typealias Context = FailingContext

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
    static func failing<E: Error>() -> FailingBackend<CombinedErrors<E, TestLaunchFailure>> where Self == FailingBackend<CombinedErrors<E, TestLaunchFailure>> {
        FailingBackend()
    }

    static func failing() -> FailingBackend<BackendErrors<TestLaunchFailure>> where Self == FailingBackend<BackendErrors<TestLaunchFailure>> {
        FailingBackend()
    }
}

@Suite("Typed failure ergonomics")
struct TypedFailureTests {
    @Test func pushDrainExposesOnlyBackendFailureForNonthrowingBody() async {
        let consumed = Mutex(false)
        let source = Pull(shape: Shape(1)) { _ in 42 }
        let sink = Push(shape: source.shape) { (_: Index<1>, _: Int) in
            consumed.withLock { $0 = true }
        }
        let run: () async throws(TestLaunchFailure) -> Void = {
            try await sink.drain(from: source, using: .failing())
        }
        await #expect(throws: TestLaunchFailure.unavailable) { try await run() }
        #expect(!consumed.withLock { $0 })
    }

    @Test(arguments: [false, true])
    func pushDrainReportsSourceOrSinkBodyFailure(sourceFails: Bool) {
        let consumed = Mutex<[Int]>([])
        let source = Pull<1, SourceFailure, Int>(shape: Shape(3)) { index throws(SourceFailure) in
            if sourceFails, index[0] == 1 {
                throw .stopped(1)
            }
            return index[0]
        }
        let sink = Push<1, SourceFailure, Int>(shape: source.shape) { _, value throws(SourceFailure) in
            if !sourceFails, value == 1 {
                throw .stopped(1)
            }
            consumed.withLock { $0.append(value) }
        }
        // The narrow signature pins policy simplification at compile time.
        let run: () throws(SourceFailure) -> Void = {
            try sink.drain(from: source, using: TestBackend())
        }
        #expect(throws: SourceFailure.stopped(1)) { try run() }
        #expect(consumed.withLock { $0 } == [0])
    }

    @Test(arguments: [false, true])
    func pushDrainPreservesBothFailureOrigins(failLaunch: Bool) async {
        let sink = Push<1, SourceFailure, Int>(shape: Shape(1)) { _, _ throws(SourceFailure) in
            throw .stopped(0)
        }
        let source = Pull<1, SourceFailure, Int>(shape: sink.shape) { _ in 42 }
        let run: () async throws(ExecutionError<SourceFailure, TestLaunchFailure>) -> Void = {
            try await sink.drain(
                from: source, using: FallibleTestBackend(), with: FailingContext(shouldFail: failLaunch)
            )
        }
        let expected: ExecutionError<SourceFailure, TestLaunchFailure> = failLaunch
            ? .backend(.unavailable) : .body(.stopped(0))
        await #expect(throws: expected) { try await run() }
    }

    @Test func nonthrowingPullConstructorsInferNever() {
        func acceptsRank1Never(_ pull: Pull<1, Never, Int>) -> Int {
            pull.shape.size
        }

        func acceptsRank2Never(_ pull: Pull<2, Never, Int>) -> Int {
            pull.shape.size
        }

        #expect(acceptsRank1Never(Pull(shape: Shape(3)) { $0[0] }) == 3)
        #expect(acceptsRank2Never(Pull(shape: Shape(2, 2)) { ix in ix[0] + ix[1] }) == 4)
    }

    @Test func nonthrowingPushConstructorsInferNever() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        func acceptsRank1Never(_ push: Push<1, Never, Int>) -> Int {
            push.shape.size
        }

        func acceptsRank2Never(_ push: Push<2, Never, Int>) -> Int {
            push.shape.size
        }

        #expect(acceptsRank1Never(Push(into: buffer)) == 4)
        #expect(acceptsRank2Never(Push(shape: Shape(2, 2), into: buffer)) == 4)
    }

    @Test func throwingPullCanInitializeUninitializedBuffer() throws {
        let source = Pull<1, SourceFailure, Int>(shape: Shape(3)) { ix in
            ix[0] * 10
        }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        var initialized = false
        defer {
            if initialized {
                buffer.deinitialize()
            }
            buffer.deallocate()
        }

        try source.drain(initializing: buffer, using: TestBackend())
        initialized = true

        #expect(Array(buffer) == [0, 10, 20])
    }

    @Test func initializingDrainPropagatesProducerFailure() {
        let source = Pull<1, SourceFailure, Int>(shape: Shape(3)) {
            (ix: Index<1>) throws(SourceFailure) -> Int in
            if ix[0] == 1 {
                throw .stopped(ix[0])
            }
            return ix[0]
        }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        defer {
            // Int is BitwiseCopyable, so partially initialized storage needs no destruction.
            buffer.deallocate()
        }

        #expect(throws: SourceFailure.stopped(1)) {
            try source.drain(initializing: buffer, using: TestBackend())
        }
    }

    @Test func generalDrainClassifiesBodyFailure() async {
        let source = Pull<1, SourceFailure, Int>(shape: Shape(3)) {
            (ix: Index<1>) throws(SourceFailure) -> Int in
            if ix[0] == 1 {
                throw .stopped(ix[0])
            }
            return ix[0]
        }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        await #expect(throws: ExecutionError<SourceFailure, TestLaunchFailure>.body(.stopped(1))) {
            try await source.drain(into: buffer, using: FallibleTestBackend(), with: FailingContext(shouldFail: false))
        }
    }

    @Test func generalDrainClassifiesBackendFailure() async {
        let source = Pull<1, SourceFailure, Int>(shape: Shape(1)) { _ in 42 }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 1)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        await #expect(throws: ExecutionError<SourceFailure, TestLaunchFailure>.backend(.unavailable)) {
            try await source.drain(into: buffer, using: .failing())
        }
    }

    @Test func explicitContextOverridesBackendDefault() async throws {
        let source = Pull(shape: Shape(2)) { $0[0] + 1 }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        try await source.drain(
            into: buffer,
            using: .failing(),
            with: FailingContext(shouldFail: false)
        )

        #expect(Array(buffer) == [1, 2])
    }

    @Test func pushDrainForwardsExplicitBackendContext() async throws {
        let source = Pull(shape: Shape(2)) { $0[0] + 3 }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }
        let sink = Push(shape: source.shape, into: buffer)

        try await sink.drain(
            from: source,
            using: .failing(),
            with: FailingContext(shouldFail: false)
        )

        #expect(Array(buffer) == [3, 4])
    }

    @Test func nonthrowingBodyExposesOnlyBackendFailure() async {
        let source = Pull(shape: Shape(1)) { _ in 42 }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 1)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        await #expect(throws: TestLaunchFailure.unavailable) {
            try await source.drain(into: buffer, using: .failing())
        }
    }

    @Test func nonthrowingBodyAndBackendNeedNoTry() {
        let source = Pull(shape: Shape(2)) { $0[0] + 1 }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        source.drain(into: buffer, using: TestBackend())

        #expect(Array(buffer) == [1, 2])
    }

    @Test func explicitlyTypedPushCanInitializeUninitializedBuffer() throws {
        let source = Pull<1, SourceFailure, Int>(shape: Shape(3)) { ix in
            ix[0] + 1
        }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        var initialized = false
        defer {
            if initialized {
                buffer.deinitialize()
            }
            buffer.deallocate()
        }

        let sink = Push<1, SourceFailure, Int>(initializing: buffer)
        try sink.drain(from: source, using: TestBackend())
        initialized = true

        #expect(Array(buffer) == [1, 2, 3])
    }
}
