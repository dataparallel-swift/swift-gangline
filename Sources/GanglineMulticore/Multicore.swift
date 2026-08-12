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
import GanglineCore

/// A structured-concurrency multicore backend.
///
/// `Par` divides the row-major index domain into contiguous chunks and submits
/// one child task per chunk to Swift's cooperative global executor. It is
/// intended for synchronous, CPU-bound body work; it does not own a dedicated
/// thread pool.
///
/// The backend cannot fail independently of the body and deliberately ignores
/// task cancellation, so its `Failure` type is `Never`. Body invocations may
/// continue after another invocation throws. The reported body failure is
/// selected nondeterministically after every submitted child task completes.
public enum Par: Backend {
    public typealias Failure = Never

    /// Scheduling configuration for one multicore execution.
    public struct Context: Hashable, Sendable {
        /// The maximum number of child tasks submitted for one execution.
        ///
        /// An execution with fewer elements submits at most one task per
        /// element. The backend may submit fewer tasks after chunking the index
        /// domain.
        public let maximumTaskCount: Int

        /// Creates a scheduling context.
        ///
        /// - Precondition: `maximumTaskCount` is positive.
        public init(maximumTaskCount: Int) {
            precondition(
                maximumTaskCount > 0,
                "Par.Context maximum task count must be positive"
            )
            self.maximumTaskCount = maximumTaskCount
        }
    }

    /// A context targeting eight chunks per active logical processor.
    ///
    /// Extra chunks allow Swift's global executor to balance bodies whose cost
    /// varies by index. The heuristic may evolve without changing `Par`'s
    /// execution semantics.
    public static let defaultContext: Context = {
        let processorCount = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let maximumTaskCount = processorCount > Int.max / 8
            ? Int.max
            : processorCount * 8
        return Context(maximumTaskCount: maximumTaskCount)
    }()

    /// Executes `body` concurrently over contiguous row-major chunks.
    ///
    /// `Par` ignores task cancellation. It stops the remainder of a chunk when
    /// its body throws, permits other chunks to finish, and returns only after
    /// every submitted child task has completed.
    @inlinable
    public static func parallelFor<let Rank: Int, BodyFailure: Error>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, Never>) {
        guard shape.size > 0 else { return }

        let chunkCount = min(shape.size, context.maximumTaskCount)
        let chunkSize = shape.size / chunkCount
        let largerChunkCount = shape.size % chunkCount

        let bodyFailure = await withTaskGroup(of: BodyFailure?.self) { group in
            for chunk in 0 ..< chunkCount {
                let start = chunk * chunkSize + min(chunk, largerChunkCount)
                let count = chunkSize + (chunk < largerChunkCount ? 1 : 0)
                group.addTask {
                    if Rank == 1 {
                        var index = Index<Rank>(repeating: 0)
                        for offset in start ..< start + count {
                            index[0] = offset
                            do {
                                try body(index)
                            } catch let failure as BodyFailure {
                                // Swift 6.2 erases a caught typed error to `any Error`.
                                return failure
                            } catch {
                                preconditionFailure("typed body threw an unexpected error type")
                            }
                        }
                        return nil
                    }

                    var index = shape.delinearize(start)
                    for offset in 0 ..< count {
                        do {
                            try body(index)
                        } catch let failure as BodyFailure {
                            // Swift 6.2 erases a caught typed error to `any Error`.
                            return failure
                        } catch {
                            preconditionFailure("typed body threw an unexpected error type")
                        }

                        guard offset + 1 < count else { continue }
                        var axis = Rank - 1
                        while axis >= 0 {
                            index[axis] += 1
                            if index[axis] < shape.extent[axis] {
                                break
                            }
                            index[axis] = 0
                            axis -= 1
                        }
                    }
                    return nil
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

        if let bodyFailure {
            throw .body(bodyFailure)
        }
    }
}
