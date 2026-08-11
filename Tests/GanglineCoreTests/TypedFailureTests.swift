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
import Testing

private enum SourceFailure: Error, Equatable, Sendable {
    case stopped(Int)
}

private enum BackendFailure: Error, Equatable, Sendable {
    case unavailable
}

private typealias TestBackend = ReferenceSequentialBackend<Never>
private typealias FallibleTestBackend = ReferenceSequentialBackend<BackendFailure>

private enum FailingBackend: Backend {
    typealias Failure = BackendFailure

    struct Context: Sendable {
        let shouldFail: Bool
    }

    static let defaultContext = Context(shouldFail: true)

    static func parallelFor<let Rank: Int, BodyFailure: Error>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, BackendFailure>) {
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

@Suite("Typed failure ergonomics")
struct TypedFailureTests {
    @Test func nonthrowingPullConstructorsInferNever() {
        func acceptsRank1Never(_ pull: Pull<1, Never, Int>) -> Int {
            pull.shape.size
        }

        func acceptsRank2Never(_ pull: Pull<2, Never, Int>) -> Int {
            pull.shape.size
        }

        #expect(acceptsRank1Never(Pull(shape: Shape([3])) { $0[0] }) == 3)
        #expect(acceptsRank2Never(Pull(shape: Shape([2, 2])) { ix in ix[0] + ix[1] }) == 4)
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
        #expect(acceptsRank2Never(Push(shape: Shape([2, 2]), into: buffer)) == 4)
    }

    @Test func throwingPullCanInitializeUninitializedBuffer() async throws {
        let source = Pull<1, SourceFailure, Int>(shape: Shape([3])) { ix in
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

        try await source.drain(initializing: buffer, using: TestBackend.self)
        initialized = true

        #expect(Array(buffer) == [0, 10, 20])
    }

    @Test func initializingDrainPropagatesProducerFailure() async {
        let source = Pull<1, SourceFailure, Int>(shape: Shape([3])) {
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

        await #expect(throws: SourceFailure.stopped(1)) {
            try await source.drain(initializing: buffer, using: TestBackend.self)
        }
    }

    @Test func generalDrainClassifiesBodyFailure() async {
        let source = Pull<1, SourceFailure, Int>(shape: Shape([3])) {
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

        await #expect(throws: ExecutionError<SourceFailure, BackendFailure>.body(.stopped(1))) {
            try await source.drain(into: buffer, using: FallibleTestBackend.self)
        }
    }

    @Test func generalDrainClassifiesBackendFailure() async {
        let source = Pull<1, SourceFailure, Int>(shape: Shape([1])) { _ in 42 }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 1)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        await #expect(throws: ExecutionError<SourceFailure, BackendFailure>.backend(.unavailable)) {
            try await source.drain(into: buffer, using: FailingBackend.self)
        }
    }

    @Test func explicitContextOverridesBackendDefault() async throws {
        let source = Pull(shape: Shape([2])) { $0[0] + 1 }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        try await source.drain(
            into: buffer,
            using: FailingBackend.self,
            with: FailingBackend.Context(shouldFail: false)
        )

        #expect(Array(buffer) == [1, 2])
    }

    @Test func pushDrainForwardsExplicitBackendContext() async throws {
        let source = Pull(shape: Shape([2])) { $0[0] + 3 }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }
        let sink = Push(shape: source.shape, into: buffer)

        try await sink.drain(
            from: source,
            using: FailingBackend.self,
            with: FailingBackend.Context(shouldFail: false)
        )

        #expect(Array(buffer) == [3, 4])
    }

    @Test func nonthrowingBodyExposesOnlyBackendFailure() async {
        let source = Pull(shape: Shape([1])) { _ in 42 }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 1)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        await #expect(throws: BackendFailure.unavailable) {
            try await source.drain(into: buffer, using: FailingBackend.self)
        }
    }

    @Test func nonthrowingBodyAndBackendNeedNoTry() async {
        let source = Pull(shape: Shape([2])) { $0[0] + 1 }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        await source.drain(into: buffer, using: TestBackend.self)

        #expect(Array(buffer) == [1, 2])
    }

    @Test func explicitlyTypedPushCanInitializeUninitializedBuffer() async throws {
        let source = Pull<1, SourceFailure, Int>(shape: Shape([3])) { ix in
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
        try await sink.drain(from: source, using: TestBackend.self)
        initialized = true

        #expect(Array(buffer) == [1, 2, 3])
    }
}
