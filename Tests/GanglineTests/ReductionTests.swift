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
import GanglineTestKit
import Synchronization
import Testing

private enum ReductionFailure: Error, Equatable, Sendable {
    case combine(Int)
    case output
}

@Suite("Chunk reduction")
struct ChunkReductionTests {
    @Test(arguments: [0, 1, 2, 3, 17, 129], [1, 2, 3, 8, 256])
    func visitsOnceAndReusesScratch(count: Int, chunks: Int) async {
        let visits = (0 ..< count).map { _ in ReductionVisit() }
        let source = Pull(shape: Shape<2>([1, count])) { index in
            visits[index[1]].count.wrappingAdd(1, ordering: .relaxed)
            return index[1] + 1
        }
        let required = chunkReductionScratchCount(count, chunkCount: chunks)
        let scratch = TestStorage(repeating: -1, count: required + 1)
        let output = TestStorage(repeating: -1, count: 1)
        for _ in 0 ..< 2 {
            await source.reduceChunks(
                10, +, into: output.view(shape: Shape<0>([])).sink,
                scratch: scratch.view(shape: Shape([scratch.count])),
                chunkCount: chunks, using: ReferenceTaskGroupBackend()
            )
            #expect(output[0] == 10 + count * (count + 1) / 2)
        }
        #expect(visits.allSatisfy { $0.count.load(ordering: .relaxed) == 2 })
        #expect(scratch[required] == -1)
        #expect(required == (count > 1 ? min(count, chunks) : 0))
    }

    @Test(arguments: [
        (1, "(s,((((a,b),c),d),e))"),
        (2, "((s,((a,b),c)),(d,e))"),
        (3, "(((s,(a,b)),(c,d)),e)"),
        (8, "(((((s,a),b),c),d),e)"),
    ])
    func fixedGrouping(chunks: Int, expected: String) {
        let source = Pull(from: ["a", "b", "c", "d", "e"])
        let scratch = TestStorage(repeating: "unused", count: chunkReductionScratchCount(5, chunkCount: chunks))
        let output = TestStorage(repeating: "unset", count: 1)
        let calls = Atomic(0)
        source.reduceChunks(
            "s", { lhs, rhs in
                calls.wrappingAdd(1, ordering: .relaxed)
                return "(\(lhs),\(rhs))"
            }, into: output.view(shape: Shape<0>([])).sink,
            scratch: scratch.view(shape: Shape([scratch.count])), chunkCount: chunks, using: .sequential()
        )
        #expect(output[0] == expected)
        #expect(calls.load(ordering: .relaxed) == 5)
    }

    @Test func scalarAndEmptySinkFusion() {
        let output = TestStorage(repeating: -1.0, count: 1)
        let scratch = TestStorage(repeating: 0, count: 0).view(shape: Shape([0]))
        let sink = output.view(shape: Shape<0>([])).sink.contramap { Double($0 as Int) / 2 }
        fill(shape: Shape<0>([]), repeating: 6).reduceChunks(
            4, +, into: sink, scratch: scratch, chunkCount: 4, using: .sequential()
        )
        #expect(output[0] == 5)
        let calls = Atomic(0)
        fill(shape: Shape<3>([2, 0, 4]), repeating: 99).reduceChunks(
            8, { lhs, rhs in
                calls.wrappingAdd(1, ordering: .relaxed)
                return lhs + rhs
            }, into: sink, scratch: scratch, chunkCount: 4, using: .sequential()
        )
        #expect(output[0] == 4)
        #expect(calls.load(ordering: .relaxed) == 0)
    }

    @Test(arguments: [false, true])
    func typedSourceAndCombineFailure(bodyFails: Bool) async throws {
        let source = Pull<1, ReductionFailure, Int>(shape: Shape([17])) { index throws(ReductionFailure) in
            if bodyFails, index[0] == 3 {
                throw .combine(99)
            }
            return index[0] + 1
        }
        let scratch = TestStorage(repeating: 0, count: 4)
        let output = TestStorage(repeating: -1, count: 1)
        let sink = output.view(shape: Shape<0>([])).sink.setFailureType(to: ReductionFailure.self)
        let combine: @Sendable (Int, Int) throws(ReductionFailure) -> Int = { lhs, rhs throws(ReductionFailure) in
            if !bodyFails {
                throw .combine(99)
            }
            return lhs + rhs
        }
        await #expect(throws: ReductionFailure.combine(99)) {
            try await source.reduceChunks(
                0, combine, into: sink, scratch: scratch.view(shape: Shape([4])),
                chunkCount: 4, using: ReferenceTaskGroupBackend<ReductionFailure>()
            )
        }
        #expect(output[0] == -1)
        try Pull(from: Array(1 ... 17)).setFailureType(to: ReductionFailure.self).reduceChunks(
            0, +, into: sink, scratch: scratch.view(shape: Shape([4])),
            chunkCount: 4, using: .sequential()
        )
        #expect(output[0] == 153)
    }

    @Test(arguments: [1, 2])
    func backendFailuresDoNotCommit(launch: Int) async {
        let scratch = TestStorage(repeating: 0, count: 3)
        let output = TestStorage(repeating: -1, count: 1)
        let operation: () async throws(ReductionBackendFailure) -> Void = {
            try await Pull(from: Array(1 ... 17)).reduceChunks(
                10, +, into: output.view(shape: Shape<0>([])).sink,
                scratch: scratch.view(shape: Shape([3])), chunkCount: 3,
                using: .failing(), with: ReductionLaunchState(failAt: launch)
            )
        }
        await #expect(throws: ReductionBackendFailure.launch(launch)) { try await operation() }
        #expect(output[0] == -1)
    }

    @Test func finalCombineAndSinkFailures() {
        let source = Pull(from: [1, 2, 3, 4]).setFailureType(to: ReductionFailure.self)
        let scratch = TestStorage(repeating: 0, count: 2)
        let output = TestStorage(repeating: -1, count: 1)
        #expect(throws: ReductionFailure.combine(99)) {
            try source.reduceChunks(
                100, { lhs, rhs throws(ReductionFailure) in
                    if lhs >= 100 {
                        throw .combine(99)
                    }
                    return lhs + rhs
                }, into: output.view(shape: Shape<0>([])).sink.setFailureType(to: ReductionFailure.self),
                scratch: scratch.view(shape: Shape([2])), chunkCount: 2, using: .sequential()
            )
        }
        #expect(output[0] == -1)
        let sink = Push<0, ReductionFailure, Int>(shape: Shape([])) { _, _ throws(ReductionFailure) in
            throw .output
        }
        #expect(throws: ReductionFailure.output) {
            try source.reduceChunks(
                0, +, into: sink, scratch: scratch.view(shape: Shape([2])), chunkCount: 2, using: .sequential()
            )
        }
    }

    @Test(arguments: [false, true])
    func preservesCombinedFailureOrigin(bodyFails: Bool) async {
        let source = Pull<1, ReductionFailure, Int>(shape: Shape([3])) { _ throws(ReductionFailure) in
            throw .combine(99)
        }
        let scratch = TestStorage(repeating: 0, count: 2)
        let expected: ExecutionError<ReductionFailure, ReductionBackendFailure> = bodyFails
            ? .body(.combine(99)) : .backend(.launch(1))
        await #expect(throws: expected) {
            try await source.reduceChunks(
                0, +, into: discard(shape: Shape<0>([])).setFailureType(to: ReductionFailure.self),
                scratch: scratch.view(shape: Shape([2])), chunkCount: 2,
                using: .failing(), with: ReductionLaunchState(failAt: bodyFails ? .max : 1)
            )
        }
    }

    @Test func rejectsInvalidWorkspaceAndChunkCounts() async {
        await #expect(processExitsWith: .failure) { _ = chunkReductionScratchCount(-1, chunkCount: 1) }
        await #expect(processExitsWith: .failure) { _ = chunkReductionScratchCount(0, chunkCount: 0) }
        await #expect(processExitsWith: .failure) {
            Pull(from: [1, 2, 3]).reduceChunks(
                0, +, into: discard(shape: Shape<0>([])),
                scratch: TestStorage(repeating: 0, count: 1).view(shape: Shape([1])),
                chunkCount: 2, using: .sequential()
            )
        }
        #expect(chunkReductionScratchCount(Int.max, chunkCount: Int.max) == Int.max)
    }

    @Test func nontrivialFailureCleanupAndReuse() throws {
        let lifetime = ReductionLifetime()
        let initial = ReductionTrackedElement(10, lifetime: lifetime)
        do {
            let source = Pull<1, ReductionFailure, ReductionTrackedElement>(shape: Shape([17])) { index in
                ReductionTrackedElement(index[0] + 1, lifetime: lifetime)
            }
            let scratch = TestStorage(repeating: initial, count: 4)
            let output = TestStorage(repeating: initial, count: 1)
            let sink = output.view(shape: Shape<0>([])).sink.setFailureType(to: ReductionFailure.self)
            #expect(throws: ReductionFailure.combine(99)) {
                try source.reduceChunks(
                    initial, { _, _ throws(ReductionFailure) in throw .combine(99) },
                    into: sink, scratch: scratch.view(shape: Shape([4])), chunkCount: 4, using: .sequential()
                )
            }
            #expect(output[0] === initial)
            try source.reduceChunks(
                initial, { lhs, rhs in ReductionTrackedElement(lhs.value + rhs.value, lifetime: lifetime) },
                into: sink, scratch: scratch.view(shape: Shape([4])), chunkCount: 4, using: .sequential()
            )
            #expect(output[0].value == 163)
        }
        withExtendedLifetime(initial) {
            #expect(lifetime.constructions.load(ordering: .relaxed) == lifetime.destructions.load(ordering: .relaxed) + 1)
        }
    }
}

private enum ReductionBackendFailure: Error, Equatable, Sendable {
    case launch(Int)
}

private final class ReductionLaunchState: Sendable {
    let launches = Atomic(0)
    let failAt: Int

    init(failAt: Int) {
        self.failAt = failAt
    }
}

private struct ReductionFailingBackend<P: ExecutionErrorPolicy>: Backend where P.BackendFailure == ReductionBackendFailure {
    typealias Errors = P
    typealias Context = ReductionLaunchState

    static var defaultContext: Context {
        ReductionLaunchState(failAt: .max)
    }

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(P.Failure) {
        let launch = context.launches.wrappingAdd(1, ordering: .relaxed).newValue
        if launch == context.failAt {
            throw P.backend(.launch(launch))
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
    static func failing<E: Error>() -> ReductionFailingBackend<CombinedErrors<E, ReductionBackendFailure>> where Self == ReductionFailingBackend<CombinedErrors<E, ReductionBackendFailure>> {
        ReductionFailingBackend()
    }

    static func failing() -> ReductionFailingBackend<BackendErrors<ReductionBackendFailure>> where Self == ReductionFailingBackend<BackendErrors<ReductionBackendFailure>> {
        ReductionFailingBackend()
    }
}

private final class ReductionLifetime: Sendable {
    let constructions = Atomic(0)
    let destructions = Atomic(0)
}

private final class ReductionVisit: Sendable {
    let count = Atomic(0)
}

private final class ReductionTrackedElement: @unchecked Sendable {
    let value: Int
    let lifetime: ReductionLifetime

    init(_ value: Int, lifetime: ReductionLifetime) {
        self.value = value
        self.lifetime = lifetime
        lifetime.constructions.wrappingAdd(1, ordering: .relaxed)
    }

    deinit {
        lifetime.destructions.wrappingAdd(1, ordering: .relaxed)
    }
}

private func reduceWithTestStorage<let Rank: Int, Failure: Error, Element: Sendable, B: SynchronousBackend>(
    _ source: Pull<Rank, Failure, Element>,
    identity: Element,
    using backend: B,
    with context: B.Context = B.defaultContext,
    _ combine: @Sendable @escaping (Element, Element) throws(Failure) -> Element
) throws(B.Failure) -> Element where B.BodyFailure == Failure {
    let scratch = TestStorage(repeating: identity, count: treeReductionScratchCount(source.shape.size))
    let output = TestStorage(repeating: identity, count: 1)
    try source.reduceTree(
        identity,
        combine,
        into: output.view(shape: Shape<0>([])).sink.setFailureType(to: Failure.self),
        scratch: scratch.view(shape: Shape([scratch.count])),
        using: backend,
        with: context
    )
    return output[0]
}

private func reduceWithTestStorage<let Rank: Int, Failure: Error, Element: Sendable, B: Backend>(
    _ source: Pull<Rank, Failure, Element>,
    identity: Element,
    using backend: B,
    with context: B.Context = B.defaultContext,
    _ combine: @Sendable @escaping (Element, Element) throws(Failure) -> Element
) async throws(B.Failure) -> Element where B.BodyFailure == Failure {
    let scratch = TestStorage(repeating: identity, count: treeReductionScratchCount(source.shape.size))
    let output = TestStorage(repeating: identity, count: 1)
    try await source.reduceTree(
        identity,
        combine,
        into: output.view(shape: Shape<0>([])).sink.setFailureType(to: Failure.self),
        scratch: scratch.view(shape: Shape([scratch.count])),
        using: backend,
        with: context
    )
    return output[0]
}

@Suite("Tree reduction")
struct ReductionTests {
    @Test(arguments: [Shape<3>([0, 2, 3]), Shape<3>([1, 1, 1]), Shape<3>([3, 3, 3])])
    func directPassesPreserveHigherRankTraversal(shape: Shape<3>) async {
        let visits = (0 ..< shape.size).map { _ in ReductionVisit() }
        let source = Pull(shape: shape) { index in
            let offset = shape.linearize(index)
            visits[offset].count.wrappingAdd(1, ordering: .relaxed)
            return offset + 1
        }
        let result = await reduceWithTestStorage(source, identity: 17, using: ReferenceTaskGroupBackend(), +)
        #expect(result == 17 + shape.size * (shape.size + 1) / 2)
        #expect(visits.allSatisfy { $0.count.load(ordering: .relaxed) == 1 })
    }

    @Test func concurrentReductionVisitsEverySourceIndexOnce() async {
        let count = 129
        let visits = (0 ..< count).map { _ in ReductionVisit() }
        let source = Pull(shape: Shape([count])) { index in
            visits[index[0]].count.wrappingAdd(1, ordering: .relaxed)
            return index[0] + 1
        }
        let scratch = TestStorage(repeating: 0, count: treeReductionScratchCount(count))
        let output = TestStorage(repeating: 0, count: 1)
        await source.reduceTree(
            10, +, into: output.view(shape: Shape<0>([])).sink,
            scratch: scratch.view(shape: Shape([scratch.count])), using: ReferenceTaskGroupBackend()
        )
        #expect(output[0] == 10 + count * (count + 1) / 2)
        #expect(visits.allSatisfy { $0.count.load(ordering: .relaxed) == 1 })
    }

    @Test func finalCombineFailureDoesNotCommit() {
        let source = Pull(from: [42]).setFailureType(to: ReductionFailure.self)
        let scratch = TestStorage(repeating: 0, count: 0).view(shape: Shape([0]))
        let output = TestStorage(repeating: -1, count: 1)
        let sink = output.view(shape: Shape<0>([])).sink.setFailureType(to: ReductionFailure.self)
        let combining: @Sendable (Int, Int) throws(ReductionFailure) -> Int = { _, _ throws(ReductionFailure) in
            throw .combine(1)
        }
        #expect(throws: ReductionFailure.combine(1)) {
            try source.reduceTree(0, combining, into: sink, scratch: scratch, using: .sequential())
        }
        #expect(output[0] == -1)
    }

    @Test func cancellationDoesNotSkipPasses() async {
        let result = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            let source = Pull(from: [1, 2, 3, 4, 5])
            let scratch = TestStorage(repeating: 0, count: treeReductionScratchCount(5))
            let output = TestStorage(repeating: 0, count: 1)
            source.reduceTree(
                10, +, into: output.view(shape: Shape<0>([])).sink,
                scratch: scratch.view(shape: Shape([scratch.count])), using: .sequential()
            )
            return (Task.isCancelled, output[0])
        }.value
        #expect(result.0)
        #expect(result.1 == 25)
    }

    @Test(arguments: [
        (0, "seed"),
        (1, "(seed,a)"),
        (3, "(seed,((a,b),c))"),
        (4, "(seed,((a,b),(c,d)))"),
        (5, "(seed,(((a,b),(c,d)),e))"),
    ])
    func pinsTreeGroupingAndSingleInitialResult(count: Int, expected: String) {
        let values = Array(["a", "b", "c", "d", "e"].prefix(count))
        let source = Pull(from: values)
        let scratch = TestStorage(repeating: "unused", count: treeReductionScratchCount(count))
        let output = TestStorage(repeating: "unset", count: 1)
        let calls = Atomic(0)

        source.reduceTree(
            "seed",
            { lhs, rhs in
                calls.wrappingAdd(1, ordering: .relaxed)
                return "(\(lhs),\(rhs))"
            },
            into: output.view(shape: Shape<0>([])).sink,
            scratch: scratch.view(shape: Shape([scratch.count])),
            using: .sequential()
        )
        #expect(output[0] == expected)
        #expect(calls.load(ordering: .relaxed) == count)
    }

    @Test func scalarInputAndOversizedScratch() {
        let scratch = TestStorage(repeating: -1, count: 4)
        let output = TestStorage(repeating: 0, count: 1)
        fill(shape: Shape<0>([]), repeating: 42).reduceTree(
            10, +,
            into: output.view(shape: Shape<0>([])).sink,
            scratch: scratch.view(shape: Shape([scratch.count])),
            using: .sequential()
        )
        #expect(output[0] == 52)
        #expect((0 ..< scratch.count).map { scratch[$0] } == [-1, -1, -1, -1])
    }

    @Test func fusesTypeChangingAverageIntoFinalSink() {
        let source = Pull(from: [2, 4, 6, 8])
        let scratch = TestStorage(repeating: 0, count: treeReductionScratchCount(4))
        let output = TestStorage(repeating: -1.0, count: 1)
        let commits = Atomic(0)
        let sink = output.view(shape: Shape<0>([])).sink.contramap { (sum: Int) in
            commits.wrappingAdd(1, ordering: .relaxed)
            return Double(sum) / Double(source.shape.size)
        }

        source.reduceTree(
            0, +, into: sink,
            scratch: scratch.view(shape: Shape([scratch.count])), using: .sequential()
        )
        #expect(output[0] == 5)
        #expect(commits.load(ordering: .relaxed) == 1)
    }

    @Test func routesFinalCommitThroughReversedVectorSink() {
        let source = Pull(from: [1, 2, 3, 4, 5])
        let required = treeReductionScratchCount(5)
        let scratch = TestStorage(repeating: -1, count: required + 2)
        let output = TestStorage(repeating: -1, count: 3)
        let sink = scatter(
            into: output.view(shape: Shape([3])).sink.reversed(),
            shape: Shape<0>([])
        ) { _ in [0] }

        source.reduceTree(
            10, +, into: sink,
            scratch: scratch.view(shape: Shape([scratch.count])), using: .sequential()
        )
        #expect((0 ..< 3).map { output[$0] } == [-1, -1, 25])
        #expect(scratch[required] == -1)
        #expect(scratch[required + 1] == -1)
    }

    @Test func rejectsInvalidScratchCounts() async {
        await #expect(processExitsWith: .failure) {
            _ = treeReductionScratchCount(-1)
        }
        await #expect(processExitsWith: .failure) {
            let scratch = TestStorage(repeating: 0, count: 2)
            Pull(from: [1, 2, 3]).reduceTree(
                0, +, into: discard(shape: Shape<0>([])),
                scratch: scratch.view(shape: Shape([2])), using: .sequential()
            )
        }
        #expect(treeReductionScratchCount(Int.max) == Int.max)
    }

    @Test func bodyOnlyFailureUsesPipelineType() async {
        let source = Pull<1, ReductionFailure, Int>(shape: Shape([1])) { _ throws(ReductionFailure) in
            throw .combine(99)
        }
        let scratch = TestStorage(repeating: 0, count: 0).view(shape: Shape([0]))
        let output = discard(shape: Shape<0>([]), as: Int.self).setFailureType(to: ReductionFailure.self)
        let combining: @Sendable (Int, Int) throws(ReductionFailure) -> Int = { $0 + $1 }
        let operation: () async throws(ReductionFailure) -> Void = {
            try source.reduceTree(0, combining, into: output, scratch: scratch, using: .sequential())
        }
        await #expect(throws: ReductionFailure.combine(99)) { try await operation() }
    }

    @Test(arguments: [1, 2, 3, 4])
    func backendOnlyFailureAtEveryPass(launch: Int) async {
        let source = Pull(from: Array(1 ... 8))
        let scratch = TestStorage(repeating: 0, count: treeReductionScratchCount(8))
            .view(shape: Shape([treeReductionScratchCount(8)]))
        let output = TestStorage(repeating: -1, count: 1)
        let sink = output.view(shape: Shape<0>([])).sink
        let context = ReductionLaunchState(failAt: launch)
        let operation: () async throws(ReductionBackendFailure) -> Void = {
            try await source.reduceTree(0, +, into: sink, scratch: scratch,
                                        using: .failing(), with: context)
        }
        await #expect(throws: ReductionBackendFailure.launch(launch)) { try await operation() }
        #expect(output[0] == -1)
        #expect(context.launches.load(ordering: .relaxed) == launch)
    }

    @Test(arguments: [false, true])
    func preservesBothFailureChannels(bodyFails: Bool) async {
        let source = Pull<1, ReductionFailure, Int>(shape: Shape([2])) { _ throws(ReductionFailure) in
            throw .combine(99)
        }
        let scratch = TestStorage(repeating: 0, count: 1).view(shape: Shape([1]))
        let sink = discard(shape: Shape<0>([]), as: Int.self).setFailureType(to: ReductionFailure.self)
        let context = ReductionLaunchState(failAt: bodyFails ? .max : 1)
        let combining: @Sendable (Int, Int) throws(ReductionFailure) -> Int = { $0 + $1 }
        let expected: ExecutionError<ReductionFailure, ReductionBackendFailure> = bodyFails
            ? .body(.combine(99)) : .backend(.launch(1))
        await #expect(throws: expected) {
            try await source.reduceTree(0, combining, into: sink, scratch: scratch,
                                        using: .failing(), with: context)
        }
    }

    @Test(
        "Scratch count",
        arguments: zip([0, 1, 2, 3, 4, 5, 8], [0, 0, 1, 3, 3, 6, 7])
    )
    func scratchCount(input: Int, expected: Int) {
        #expect(treeReductionScratchCount(input) == expected)
    }

    @Test(
        "Caller-owned reduction storage",
        arguments: [
            (Shape<2>([0, 4]), 0),
            (Shape<2>([1, 1]), 1),
            (Shape<2>([1, 5]), 15),
            (Shape<2>([2, 4]), 36),
        ]
    )
    func callerOwnedReduction(shape: Shape<2>, expected: Int) {
        let source = Pull(shape: shape) { shape.linearize($0) + 1 }

        let result = reduceWithTestStorage(source, identity: 0, using: .sequential(), +)

        #expect(result == expected)
    }

    @Test func preservesLeftToRightOperandOrder() {
        let source = Pull(from: ["a", "b", "c", "d", "e"])

        let result = reduceWithTestStorage(source, identity: "", using: .sequential(), +)

        #expect(result == "abcde")
    }

    @Test func writesThroughExplicitScalarSinkAndReusableScratch() throws {
        let source = Pull(from: Array(1 ... 7)).setFailureType(to: ReductionFailure.self)
        let scratch = TestStorage(repeating: 0, count: treeReductionScratchCount(7))
        let scratchView = scratch.view(shape: Shape([scratch.count]))
        let output = TestStorage(repeating: -1, count: 1)
        let outputSink = output.view(shape: Shape<0>([])).sink.setFailureType(to: ReductionFailure.self)
        let calls = Atomic(0)

        #expect(throws: ReductionFailure.combine(2)) {
            try source.reduceTree(
                0,
                { lhs, rhs throws(ReductionFailure) in
                    let call = calls.wrappingAdd(1, ordering: .relaxed).newValue
                    if call == 2 {
                        throw .combine(call)
                    }
                    return lhs + rhs
                },
                into: outputSink,
                scratch: scratchView,
                using: .sequential()
            )
        }
        #expect(output[0] == -1)

        try source.reduceTree(
            0,
            { lhs, rhs throws(ReductionFailure) in lhs + rhs },
            into: outputSink,
            scratch: scratchView,
            using: .sequential()
        )
        #expect(output[0] == 28)
    }

    @Test func preservesBackendFailureBetweenPasses() async {
        let source = Pull(from: Array(1 ... 8))
        let context = ReductionLaunchState(failAt: 2)

        await #expect(
            throws: ReductionBackendFailure.launch(2)
        ) {
            let _: Int = try await reduceWithTestStorage(
                source,
                identity: 0,
                using: .failing(),
                with: context,
                +
            )
        }
        #expect(context.launches.load(ordering: .relaxed) == 2)
    }

    @Test func preservesScalarSinkFailure() {
        let output = Push<0, ReductionFailure, Int>(shape: Shape([])) { _, _ throws(ReductionFailure) in
            throw .output
        }
        let source = Pull(from: [1, 2, 3]).setFailureType(to: ReductionFailure.self)
        let scratch = TestStorage(repeating: 0, count: treeReductionScratchCount(3))

        #expect(throws: ReductionFailure.output) {
            try source.reduceTree(
                0,
                { lhs, rhs throws(ReductionFailure) in lhs + rhs },
                into: output,
                scratch: scratch.view(shape: Shape([scratch.count])),
                using: .sequential()
            )
        }
    }

    @Test func callerOwnedStorageDestroysIntermediateNontrivialValues() {
        let count = 5
        let lifetime = ReductionLifetime()
        var roots = [ReductionTrackedElement(0, lifetime: lifetime)]
        let source = Pull(shape: Shape([count])) { index in
            ReductionTrackedElement(index[0] + 1, lifetime: lifetime)
        }

        var result: ReductionTrackedElement? = reduceWithTestStorage(
            source,
            identity: roots[0],
            using: .sequential()
        ) { lhs, rhs in
            ReductionTrackedElement(lhs.value + rhs.value, lifetime: lifetime)
        }

        #expect(result?.value == 15)
        let constructions = lifetime.constructions.load(ordering: .relaxed)
        withExtendedLifetime(roots[0]) {
            #expect(lifetime.destructions.load(ordering: .relaxed) == constructions - 2)
        }
        result = nil
        roots.removeAll()
        #expect(lifetime.destructions.load(ordering: .relaxed) == constructions)
    }

    @Test func nontrivialScratchRemainsInitializedAfterFailureAndReuse() throws {
        let lifetime = ReductionLifetime()
        let identity = ReductionTrackedElement(0, lifetime: lifetime)
        do {
            let count = 7
            let scratch = TestStorage(repeating: identity, count: treeReductionScratchCount(count))
            let view = scratch.view(shape: Shape([scratch.count]))
            let output = TestStorage(repeating: identity, count: 1)
            let sink = output.view(shape: Shape<0>([])).sink.setFailureType(to: ReductionFailure.self)
            let source = Pull<1, ReductionFailure, ReductionTrackedElement>(shape: Shape([count])) {
                (index: Index<1>) throws(ReductionFailure) in
                ReductionTrackedElement(index[0] + 1, lifetime: lifetime)
            }
            let calls = Atomic(0)

            #expect(throws: ReductionFailure.combine(2)) {
                try source.reduceTree(
                    identity,
                    { lhs, rhs throws(ReductionFailure) in
                        if calls.wrappingAdd(1, ordering: .relaxed).newValue == 2 {
                            throw .combine(2)
                        }
                        return ReductionTrackedElement(lhs.value + rhs.value, lifetime: lifetime)
                    },
                    into: sink, scratch: view, using: .sequential()
                )
            }

            #expect(output[0] === identity)
            for offset in 0 ..< scratch.count {
                #expect(scratch[offset].value >= 0)
            }
            try source.reduceTree(
                identity,
                { lhs, rhs throws(ReductionFailure) in
                    ReductionTrackedElement(lhs.value + rhs.value, lifetime: lifetime)
                },
                into: sink, scratch: view, using: .sequential()
            )
            #expect(output[0].value == 28)
        }
        withExtendedLifetime(identity) {
            #expect(
                lifetime.constructions.load(ordering: .relaxed) ==
                    lifetime.destructions.load(ordering: .relaxed) + 1
            )
        }
    }
}
