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

// snippet.example
import GanglineCore
import GanglineSequential
import GanglineTestKit
import Testing

@Test(arguments: BackendConformanceCase.allCases)
func backendConformance(test: BackendConformanceCase) async {
    await test.check(.sequential(),
                     configuration: BackendConformanceConfiguration(seed: 0x5EED))
}

// snippet.end

// swiftformat:disable:next docComments
// snippet.failureExample
private enum ExampleBackendFailure: Error, Equatable {
    case unavailable
}

private struct ExampleFailingBackend: Backend {
    typealias Errors = CombinedErrors<ConformanceBodyFailure, ExampleBackendFailure>

    struct Context: Sendable {
        let shouldFail: Bool
    }

    static let defaultContext = Context(shouldFail: false)

    static func parallelFor<let Rank: Int>(
        _: Shape<Rank>,
        with context: borrowing Context,
        _: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, ExampleBackendFailure>) {
        if context.shouldFail {
            throw .backend(.unavailable)
        }
    }
}

@Test func backendFailureConformance() async {
    await BackendFailureConformanceCase.classification.check(
        ExampleFailingBackend(),
        fixture: BackendFailureConformanceFixture(
            context: .init(shouldFail: true),
            expectedFailure: .unavailable
        ),
        configuration: BackendConformanceConfiguration(seed: 0x5EED)
    )
}

// snippet.end
