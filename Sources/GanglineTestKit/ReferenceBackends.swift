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

/// A deliberately simple serial backend for package tests.
///
/// It delinearizes each offset independently and reports body errors directly.
/// This reference implementation never originates a backend failure.
package struct ReferenceSequentialBackend<BodyFailure: Error>: SynchronousBackend {
    package typealias Errors = BodyErrors<BodyFailure>
    package init() {}

    package static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) throws(BodyFailure) {
        for linear in 0 ..< shape.size {
            try body(shape.delinearize(linear))
        }
    }
}

/// A correctness-oriented concurrent backend for package tests.
///
/// It intentionally creates one child task per index. That makes concurrency
/// easy to exercise in small tests, but is not an efficient production design.
package struct ReferenceTaskGroupBackend<BodyFailure: Error>: Backend {
    package typealias Errors = BodyErrors<BodyFailure>
    package init() {}

    package static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(BodyFailure) {
        let executionError = await withTaskGroup(
            of: BodyFailure?.self
        ) { group in
            for linear in 0 ..< shape.size {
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

            var firstError: BodyFailure?
            for await failure in group {
                if firstError == nil, let failure {
                    firstError = failure
                }
            }
            return firstError
        }

        if let executionError {
            throw executionError
        }
    }
}
