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

private enum ReductionFailingBackend: Backend {
    typealias Failure = ReductionBackendFailure
    typealias Context = ReductionLaunchState

    static let defaultContext = ReductionLaunchState(failAt: .max)

    static func parallelFor<let Rank: Int, BodyFailure: Error>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, Failure>) {
        let launch = context.launches.wrappingAdd(1, ordering: .relaxed).newValue
        if launch == context.failAt {
            throw .backend(.launch(launch))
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

private func reduceWithTestStorage<let Rank: Int, Failure: Error, Element: Sendable, B: Backend>(
    _ source: Pull<Rank, Failure, Element>,
    identity: Element,
    using _: B.Type,
    with context: B.Context = B.defaultContext,
    _ combine: @Sendable @escaping (Element, Element) throws(Failure) -> Element
) async throws(ExecutionError<Failure, B.Failure>) -> Element {
    let scratch = TestStorage(repeating: identity, count: treeReductionScratchCount(source.shape.size))
    let output = TestStorage(repeating: identity, count: 1)
    try await source.reduceTree(
        identity,
        combine,
        into: output.view(shape: Shape<0>([])).sink.setFailureType(to: Failure.self),
        scratch: scratch.view(shape: Shape([scratch.count])),
        using: B.self,
        with: context
    )
    return output[0]
}

@Suite("Tree reduction")
struct ReductionTests {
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
            scratch: scratch.view(shape: Shape([scratch.count])), using: ReferenceTaskGroupBackend.self
        )
        #expect(output[0] == 10 + count * (count + 1) / 2)
        #expect(visits.allSatisfy { $0.count.load(ordering: .relaxed) == 1 })
    }

    @Test func finalCombineFailureDoesNotCommit() async {
        let source = Pull(from: [42]).setFailureType(to: ReductionFailure.self)
        let scratch = TestStorage(repeating: 0, count: 0).view(shape: Shape([0]))
        let output = TestStorage(repeating: -1, count: 1)
        let sink = output.view(shape: Shape<0>([])).sink.setFailureType(to: ReductionFailure.self)
        let combining: @Sendable (Int, Int) throws(ReductionFailure) -> Int = { _, _ throws(ReductionFailure) in
            throw .combine(1)
        }
        await #expect(throws: ReductionFailure.combine(1)) {
            try await source.reduceTree(0, combining, into: sink, scratch: scratch, using: Seq.self)
        }
        #expect(output[0] == -1)
    }

    @Test func cancellationDoesNotSkipPasses() async {
        let result = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            let source = Pull(from: [1, 2, 3, 4, 5])
            let scratch = TestStorage(repeating: 0, count: treeReductionScratchCount(5))
            let output = TestStorage(repeating: 0, count: 1)
            await source.reduceTree(
                10, +, into: output.view(shape: Shape<0>([])).sink,
                scratch: scratch.view(shape: Shape([scratch.count])), using: Seq.self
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
    func pinsTreeGroupingAndSingleInitialResult(count: Int, expected: String) async {
        let values = Array(["a", "b", "c", "d", "e"].prefix(count))
        let source = Pull(from: values)
        let scratch = TestStorage(repeating: "unused", count: treeReductionScratchCount(count))
        let output = TestStorage(repeating: "unset", count: 1)
        let calls = Atomic(0)

        await source.reduceTree(
            "seed",
            { lhs, rhs in
                calls.wrappingAdd(1, ordering: .relaxed)
                return "(\(lhs),\(rhs))"
            },
            into: output.view(shape: Shape<0>([])).sink,
            scratch: scratch.view(shape: Shape([scratch.count])),
            using: Seq.self
        )
        #expect(output[0] == expected)
        #expect(calls.load(ordering: .relaxed) == count)
    }

    @Test func scalarInputAndOversizedScratch() async {
        let scratch = TestStorage(repeating: -1, count: 4)
        let output = TestStorage(repeating: 0, count: 1)
        await fill(shape: Shape<0>([]), repeating: 42).reduceTree(
            10, +,
            into: output.view(shape: Shape<0>([])).sink,
            scratch: scratch.view(shape: Shape([scratch.count])),
            using: Seq.self
        )
        #expect(output[0] == 52)
        #expect((0 ..< scratch.count).map { scratch[$0] } == [-1, -1, -1, -1])
    }

    @Test func fusesTypeChangingAverageIntoFinalSink() async {
        let source = Pull(from: [2, 4, 6, 8])
        let scratch = TestStorage(repeating: 0, count: treeReductionScratchCount(4))
        let output = TestStorage(repeating: -1.0, count: 1)
        let commits = Atomic(0)
        let sink = output.view(shape: Shape<0>([])).sink.contramap { (sum: Int) in
            commits.wrappingAdd(1, ordering: .relaxed)
            return Double(sum) / Double(source.shape.size)
        }

        await source.reduceTree(
            0, +, into: sink,
            scratch: scratch.view(shape: Shape([scratch.count])), using: Seq.self
        )
        #expect(output[0] == 5)
        #expect(commits.load(ordering: .relaxed) == 1)
    }

    @Test func routesFinalCommitThroughReversedVectorSink() async {
        let source = Pull(from: [1, 2, 3, 4, 5])
        let required = treeReductionScratchCount(5)
        let scratch = TestStorage(repeating: -1, count: required + 2)
        let output = TestStorage(repeating: -1, count: 3)
        let sink = scatter(
            into: output.view(shape: Shape([3])).sink.reversed(),
            shape: Shape<0>([])
        ) { _ in [0] }

        await source.reduceTree(
            10, +, into: sink,
            scratch: scratch.view(shape: Shape([scratch.count])), using: Seq.self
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
            await Pull(from: [1, 2, 3]).reduceTree(
                0, +, into: discard(shape: Shape<0>([])),
                scratch: scratch.view(shape: Shape([2])), using: Seq.self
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
            try await source.reduceTree(0, combining, into: output, scratch: scratch, using: Seq.self)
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
                                        using: ReductionFailingBackend.self, with: context)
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
                                        using: ReductionFailingBackend.self, with: context)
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
    func callerOwnedReduction(shape: Shape<2>, expected: Int) async throws {
        let source = Pull(shape: shape) { shape.linearize($0) + 1 }

        let result = try await reduceWithTestStorage(source, identity: 0, using: Seq.self, +)

        #expect(result == expected)
    }

    @Test func preservesLeftToRightOperandOrder() async throws {
        let source = Pull(from: ["a", "b", "c", "d", "e"])

        let result = try await reduceWithTestStorage(source, identity: "", using: Seq.self, +)

        #expect(result == "abcde")
    }

    @Test func writesThroughExplicitScalarSinkAndReusableScratch() async throws {
        let source = Pull(from: Array(1 ... 7)).setFailureType(to: ReductionFailure.self)
        let scratch = TestStorage(repeating: 0, count: treeReductionScratchCount(7))
        let scratchView = scratch.view(shape: Shape([scratch.count]))
        let output = TestStorage(repeating: -1, count: 1)
        let outputSink = output.view(shape: Shape<0>([])).sink.setFailureType(to: ReductionFailure.self)
        let calls = Atomic(0)

        await #expect(throws: ReductionFailure.combine(2)) {
            try await source.reduceTree(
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
                using: Seq.self
            )
        }
        #expect(output[0] == -1)

        try await source.reduceTree(
            0,
            { lhs, rhs throws(ReductionFailure) in lhs + rhs },
            into: outputSink,
            scratch: scratchView,
            using: Seq.self
        )
        #expect(output[0] == 28)
    }

    @Test func preservesBackendFailureBetweenPasses() async {
        let source = Pull(from: Array(1 ... 8))
        let context = ReductionLaunchState(failAt: 2)

        await #expect(
            throws: ExecutionError<Never, ReductionBackendFailure>.backend(.launch(2))
        ) {
            let _: Int = try await reduceWithTestStorage(
                source,
                identity: 0,
                using: ReductionFailingBackend.self,
                with: context,
                +
            )
        }
        #expect(context.launches.load(ordering: .relaxed) == 2)
    }

    @Test func preservesScalarSinkFailure() async {
        let output = Push<0, ReductionFailure, Int>(shape: Shape([])) { _, _ throws(ReductionFailure) in
            throw .output
        }
        let source = Pull(from: [1, 2, 3]).setFailureType(to: ReductionFailure.self)
        let scratch = TestStorage(repeating: 0, count: treeReductionScratchCount(3))

        await #expect(throws: ReductionFailure.output) {
            try await source.reduceTree(
                0,
                { lhs, rhs throws(ReductionFailure) in lhs + rhs },
                into: output,
                scratch: scratch.view(shape: Shape([scratch.count])),
                using: Seq.self
            )
        }
    }

    @Test func callerOwnedStorageDestroysIntermediateNontrivialValues() async throws {
        let count = 5
        let lifetime = ReductionLifetime()
        var roots = [ReductionTrackedElement(0, lifetime: lifetime)]
        let source = Pull(shape: Shape([count])) { index in
            ReductionTrackedElement(index[0] + 1, lifetime: lifetime)
        }

        var result: ReductionTrackedElement? = try await reduceWithTestStorage(
            source,
            identity: roots[0],
            using: Seq.self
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

    @Test func nontrivialScratchRemainsInitializedAfterFailureAndReuse() async throws {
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

            await #expect(throws: ReductionFailure.combine(2)) {
                try await source.reduceTree(
                    identity,
                    { lhs, rhs throws(ReductionFailure) in
                        if calls.wrappingAdd(1, ordering: .relaxed).newValue == 2 {
                            throw .combine(2)
                        }
                        return ReductionTrackedElement(lhs.value + rhs.value, lifetime: lifetime)
                    },
                    into: sink, scratch: view, using: Seq.self
                )
            }

            #expect(output[0] === identity)
            for offset in 0 ..< scratch.count {
                #expect(scratch[offset].value >= 0)
            }
            try await source.reduceTree(
                identity,
                { lhs, rhs throws(ReductionFailure) in
                    ReductionTrackedElement(lhs.value + rhs.value, lifetime: lifetime)
                },
                into: sink, scratch: view, using: Seq.self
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
