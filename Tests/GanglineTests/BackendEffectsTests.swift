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
import Testing

private enum EffectBodyFailure: Error, Equatable { case rejected }
private enum EffectLaunchFailure: Error, Equatable { case unavailable }
private struct EffectContext: Sendable { let failLaunch: Bool }

private struct EffectSync<P: ExecutionErrorPolicy>: SynchronousBackend where P.BackendFailure == EffectLaunchFailure {
    typealias Errors = P
    typealias Context = EffectContext
    static var defaultContext: Context {
        Context(failLaunch: true)
    }

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>, with context: borrowing Context,
        _ body: @escaping @Sendable (Index<Rank>) throws(P.BodyFailure) -> Void
    ) throws(P.Failure) {
        try run(shape, with: context, body)
    }

    static func run<let Rank: Int>(
        _ shape: Shape<Rank>, with context: borrowing Context,
        _ body: @escaping @Sendable (Index<Rank>) throws(P.BodyFailure) -> Void
    ) throws(P.Failure) {
        if context.failLaunch {
            throw P.backend(.unavailable)
        }
        for offset in 0 ..< shape.size {
            do { try body(shape.delinearize(offset)) }
            catch { throw P.body(error) }
        }
    }
}

private struct EffectAsync<P: ExecutionErrorPolicy>: AsynchronousBackend where P.BackendFailure == EffectLaunchFailure {
    typealias Errors = P
    typealias Context = EffectContext
    static var defaultContext: Context {
        Context(failLaunch: true)
    }

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>, with context: borrowing Context,
        _ body: @escaping @Sendable (Index<Rank>) throws(P.BodyFailure) -> Void
    ) async throws(P.Failure) {
        await Task.yield()
        try EffectSync<P>.run(shape, with: context, body)
    }
}

private extension SynchronousBackend {
    static func effectSync<E: Error>() -> EffectSync<CombinedErrors<E, EffectLaunchFailure>>
        where Self == EffectSync<CombinedErrors<E, EffectLaunchFailure>>
    {
        EffectSync()
    }

    static func effectSync() -> EffectSync<BackendErrors<EffectLaunchFailure>>
        where Self == EffectSync<BackendErrors<EffectLaunchFailure>>
    {
        EffectSync()
    }
}

private extension AsynchronousBackend {
    static func effectAsync<E: Error>() -> EffectAsync<CombinedErrors<E, EffectLaunchFailure>>
        where Self == EffectAsync<CombinedErrors<E, EffectLaunchFailure>>
    {
        EffectAsync()
    }

    static func effectAsync() -> EffectAsync<BackendErrors<EffectLaunchFailure>>
        where Self == EffectAsync<BackendErrors<EffectLaunchFailure>>
    {
        EffectAsync()
    }
}

private func checkedEffectSource() -> Pull<1, EffectBodyFailure, Int> {
    Pull(shape: Shape(3)) { index throws(EffectBodyFailure) in
        if index[0] == 1 {
            throw .rejected
        }
        return index[0]
    }
}

/// These narrow signatures pin the inferred error types as well as behaviour.
private func syncBodyFailure() throws(EffectBodyFailure) {
    _ = try Array(checkedEffectSource(), using: .sequential())
}

private func syncLaunchFailure() throws(EffectLaunchFailure) {
    _ = try Array(Pull(from: [1, 2, 3]), using: .effectSync())
}

private func asyncLaunchFailure() async throws(EffectLaunchFailure) {
    _ = try await Array(Pull(from: [1, 2, 3]), using: .effectAsync())
}

private func syncCombinedFailure() throws(ExecutionError<EffectBodyFailure, EffectLaunchFailure>) {
    _ = try Array(checkedEffectSource(), using: .effectSync(), with: EffectContext(failLaunch: false))
}

private func asyncCombinedFailure() async throws(ExecutionError<EffectBodyFailure, EffectLaunchFailure>) {
    _ = try await Array(checkedEffectSource(), using: .effectAsync(), with: EffectContext(failLaunch: false))
}

@Suite("Backend execution effects")
struct BackendEffectsTests {
    @Test func synchronousTerminalsNeedNeitherTaskNorTry() {
        let source = Pull(shape: Shape(2, 2, 2)) { $0[0] * 4 + $0[1] * 2 + $0[2] }
        #expect(Array(source, using: .sequential()) == Array(0 ..< 8))
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 8)
        defer { buffer.deinitialize(); buffer.deallocate() }
        source.drain(initializing: buffer, using: .sequential())
        source.drain(into: buffer, using: .sequential())
        Push(shape: source.shape, into: buffer).drain(from: source, using: .sequential())
        #expect(Array(buffer) == Array(0 ..< 8))
    }

    @Test func contextualSyncSelectionInsideAsyncScope() async {
        #expect(Array(Pull(from: [3, 4]), using: .sequential()) == [3, 4])
        // The refined interface is also accepted by generic async code.
        func materialize<B: AsynchronousBackend>(_ backend: B) async -> [Int]
            where B.BodyFailure == Never, B.Failure == Never
        {
            await Array(Pull(from: [3, 4]), using: backend)
        }
        #expect(await materialize(Seq<Never>()) == [3, 4])
    }

    @Test func simplifiedAndCombinedErrors() async {
        #expect(throws: EffectBodyFailure.rejected) { try syncBodyFailure() }
        #expect(throws: EffectLaunchFailure.unavailable) { try syncLaunchFailure() }
        #expect(throws: ExecutionError<EffectBodyFailure, EffectLaunchFailure>.body(.rejected)) {
            try syncCombinedFailure()
        }
        await #expect(throws: EffectLaunchFailure.unavailable) { try await asyncLaunchFailure() }
        await #expect(throws: ExecutionError<EffectBodyFailure, EffectLaunchFailure>.body(.rejected)) {
            try await asyncCombinedFailure()
        }
    }

    @Test func explicitContextSharedAcrossPolicies() throws {
        let context = EffectContext(failLaunch: false)
        #expect(try Array(Pull(from: [1]), using: .effectSync(), with: context) == [1])
        let checked = Pull<1, EffectBodyFailure, Int>(shape: Shape(1)) { _ in 2 }
        #expect(try Array(checked, using: .effectSync(), with: context) == [2])
    }

    @Test func expansionForwardsContextAndPreservesFailureOrigins() async {
        typealias Error = ExecutionError<EffectBodyFailure, EffectLaunchFailure>
        let source = checkedEffectSource()
        let offsets = Pull<1, EffectBodyFailure, Int>(from: [0, 2, 2, 3])
        let sink = Push<1, EffectBodyFailure, Int>(shape: Shape(3), discarding: Int.self)
        await #expect(throws: Error.backend(.unavailable)) {
            try await source.expand(offsets: offsets, into: sink, using: .effectAsync())
        }
        await #expect(throws: Never.self) {
            try await source.expand(offsets: offsets, into: sink, using: .effectAsync(), with: EffectContext(failLaunch: false))
        }

        let nonempty = Pull<1, EffectBodyFailure, Int>(from: [0, 1, 2, 3])
        #expect(throws: Error.body(.rejected)) {
            try source.expand(offsets: nonempty, into: sink, using: .effectSync(), with: EffectContext(failLaunch: false))
        }
    }
}
