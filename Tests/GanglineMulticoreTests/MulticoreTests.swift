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

import Foundation
import Gangline
import GanglineMulticore
import GanglineSequential
import GanglineTestKit
import Synchronization
import Testing

private enum MulticoreBodyFailure: Error, Equatable, Sendable {
    case stopped(Int)
}

@Suite("Multicore backend")
struct MulticoreTests {
    @Test(
        "TestKit: ",
        arguments: BackendConformanceCase.allCases, [nil, 1, 2, 8, 128] as [Int?]
    )
    func backendConformance(test: BackendConformanceCase, maximumTaskCount: Int?) async {
        let iterations = ProcessInfo.processInfo.environment["GANGLINE_BACKEND_CONFORMANCE_ITERATIONS"]
            .flatMap(Int.init) ?? 100
        let context = maximumTaskCount.map { MulticoreContext(maximumTaskCount: $0) } ?? .defaultContext
        await test.check(
            .parallel(), context: context,
            configuration: BackendConformanceConfiguration(
                iterationCount: iterations, maximumExtent: 16, maximumShapeSize: 256, seed: 0xC0FFEE
            )
        )
    }

    @Test func executesChunksInIndependentChildTasks() async {
        let cancelledIndices = Atomic<UInt64>(0)
        let visits = Atomic(0)
        // Executor scheduling need not overlap children, even on multicore
        // hosts. Cancellation distinguishes their task scopes without timing.
        let parentWasCancelled = await Task.detached {
            await Par<Never>.parallelFor(
                Shape(16),
                with: MulticoreContext(maximumTaskCount: 2)
            ) { index in
                if index[0] == 0 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                if Task.isCancelled {
                    cancelledIndices.bitwiseOr(1 << index[0], ordering: .relaxed)
                }
                visits.wrappingAdd(1, ordering: .relaxed)
            }
            return Task.isCancelled
        }.value

        #expect(!parentWasCancelled)
        #expect(visits.load(ordering: .relaxed) == 16)
        #expect(cancelledIndices.load(ordering: .relaxed) == 0xFF)
    }

    @Test func oneTaskContextSerializesBodyCalls() async {
        let active = Atomic(0)
        let observedOverlap = Atomic(false)
        await Par<Never>.parallelFor(
            Shape(16),
            with: MulticoreContext(maximumTaskCount: 1)
        ) { _ in
            if active.wrappingAdd(1, ordering: .relaxed).oldValue > 0 {
                observedOverlap.store(true, ordering: .relaxed)
            }
            Thread.sleep(forTimeInterval: 0.001)
            active.wrappingSubtract(1, ordering: .relaxed)
        }

        let overlap = observedOverlap.load(ordering: .relaxed)
        #expect(!overlap)
    }

    @Test func contextRequiresAPositiveMaximumTaskCount() async {
        await #expect(processExitsWith: .failure) {
            _ = MulticoreContext(maximumTaskCount: 0)
        }
    }

    @Test func completesCancelledTaskWithoutShieldingBodies() async {
        let (wasCancelled, visits, cancelledVisits) = await Task.detached {
            withUnsafeCurrentTask { task in
                task?.cancel()
            }

            let visits = Atomic(0)
            let cancelledVisits = Atomic(0)
            await Par<Never>.parallelFor(
                Shape(64),
                with: MulticoreContext(maximumTaskCount: 4)
            ) { _ in
                visits.wrappingAdd(1, ordering: .relaxed)
                if Task.isCancelled {
                    cancelledVisits.wrappingAdd(1, ordering: .relaxed)
                }
            }
            return (Task.isCancelled, visits.load(ordering: .relaxed), cancelledVisits.load(ordering: .relaxed))
        }.value

        #expect(wasCancelled)
        #expect(visits == 64)
        #expect(cancelledVisits == 64)
    }

    @Test func reportsCancellationThrownByBody() async {
        await #expect(throws: CancellationError.self) {
            try await Task.detached { () async throws in
                withUnsafeCurrentTask { $0?.cancel() }
                try await Par<CancellationError>.parallelFor(
                    Shape(64),
                    with: MulticoreContext(maximumTaskCount: 4)
                ) { _ throws(CancellationError) in
                    if Task.isCancelled {
                        throw CancellationError()
                    }
                }
            }.value
        }
    }

    @Test func classifiesTypedBodyFailures() async {
        await #expect(
            throws: MulticoreBodyFailure.stopped(17)
        ) {
            try await Par<MulticoreBodyFailure>.parallelFor(
                Shape(64),
                with: MulticoreContext(maximumTaskCount: 4)
            ) { (index: Index<1>) throws(MulticoreBodyFailure) in
                if index[0] == 17 {
                    throw .stopped(index[0])
                }
            }
        }
    }

    @Test func drivesFusedPullIndexPipeline() async {
        let base = Pull(shape: Shape(1, 4)) { index in
            index[1] + 1
        }
        let reshaped = base
            .broadcast(to: Shape(3, 1, 4))
            .transposed(axes: [2, 0, 1])
            .reversed(along: 0)
            .reshape(to: Shape(2, 6))
        let source = gather(reshaped, shape: reshaped.shape) { index in
            Index(1 - index[0], 5 - index[1])
        }.indexed().map { index, value in
            index[0] * 100 + index[1] * 10 + value
        }

        let expected = Array(source, using: .sequential())
        let actual = await Array(
            source,
            using: .parallel(),
            with: MulticoreContext(maximumTaskCount: 4)
        )

        #expect(actual == expected)
    }

    @Test func drivesConcurrentPushRoutingIntoDisjointStorage() async {
        let shape = Shape(16, 16)
        let values = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
        let squares = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
        let indexedValues = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
        let scatteredValues = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
        for buffer in [values, squares, indexedValues, scatteredValues] {
            buffer.initialize(repeating: 0)
        }
        defer {
            for buffer in [values, squares, indexedValues, scatteredValues] {
                buffer.deinitialize()
                buffer.deallocate()
            }
        }

        let paired = contrazip(
            Push(shape: shape, into: values),
            Push(shape: shape, into: squares)
        ).contramap { value in
            (value, value * value)
        }
        let indexed = Push(shape: shape, into: indexedValues)
            .contramap(with: indices(shape: shape)) { value, index in
                value + shape.linearize(index)
            }
        let scattered = scatter(
            into: Push(shape: shape, into: scatteredValues),
            shape: shape
        ) { index -> Index<2>? in
            Index(shape.extent[0] - 1 - index[0], shape.extent[1] - 1 - index[1])
        }
        let sink = paired.alongside(indexed).alongside(scattered)
        let source = Pull(shape: shape) { shape.linearize($0) + 1 }

        await sink.drain(
            from: source,
            using: .parallel(),
            with: MulticoreContext(maximumTaskCount: 8)
        )

        let expected = Array(1 ... shape.size)
        #expect(Array(values) == expected)
        #expect(Array(squares) == expected.map { $0 * $0 })
        #expect(Array(indexedValues) == expected.enumerated().map { $0.element + $0.offset })
        #expect(Array(scatteredValues) == Array(expected.reversed()))
    }

    @Test func materializesNontrivialElementsConcurrently() async {
        let source = Pull(shape: Shape(64)) { index in
            "value \(index[0])"
        }

        let values = await Array(
            source,
            using: .parallel(),
            with: MulticoreContext(maximumTaskCount: 8)
        )

        #expect(values == (0 ..< 64).map { "value \($0)" })
    }
}
