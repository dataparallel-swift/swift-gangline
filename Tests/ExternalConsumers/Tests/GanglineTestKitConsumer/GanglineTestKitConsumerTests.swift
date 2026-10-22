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

private struct ConsumerBackend: Backend {
    typealias Errors = CombinedErrors<ConformanceBodyFailure, Never>

    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, Never>) {
        for linear in 0 ..< shape.size {
            do {
                try body(shape.delinearize(linear))
            } catch {
                throw .body(error)
            }
        }
    }
}

private enum ConsumerBackendFailure: Error, Equatable {
    case unavailable
}

private struct ConsumerFailingBackend: Backend {
    typealias Errors = CombinedErrors<ConformanceBodyFailure, ConsumerBackendFailure>

    static func parallelFor<let Rank: Int>(
        _: Shape<Rank>,
        with _: borrowing Void,
        _: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, ConsumerBackendFailure>) {
        throw .backend(.unavailable)
    }
}

@Test func backendConformanceFromExternalTestTarget() async {
    for test in BackendConformanceCase.allCases {
        await test.check(
            ConsumerBackend(),
            configuration: BackendConformanceConfiguration(
                iterationCount: 10,
                maximumShapeSize: 16,
                seed: 0x5EED
            )
        )
    }

    await BackendFailureConformanceCase.classification.check(
        ConsumerFailingBackend(),
        fixture: BackendFailureConformanceFixture(
            context: (),
            expectedFailure: ConsumerBackendFailure.unavailable
        ),
        configuration: BackendConformanceConfiguration(
            iterationCount: 10,
            maximumShapeSize: 16,
            seed: 0x5EED
        )
    )
}
