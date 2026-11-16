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
/// The backend does not stop work or report a backend failure due to task
/// cancellation, so its `BackendFailure` type is `Never`. Child tasks inherit
/// cancellation from the caller; bodies can observe their child's state without
/// shielding. Cancelling one child affects later bodies in that chunk, not its
/// siblings or parent. A body-thrown cancellation error is still a body failure.
/// Body invocations may continue after another invocation throws. One body
/// failure is selected nondeterministically after every submitted child joins;
/// selection has no fairness or uniform sampling guarantee.
public struct Par<BodyFailure: Error>: AsynchronousBackend {
    public typealias Errors = BodyErrors<BodyFailure>
    public typealias Context = MulticoreContext

    @inlinable
    public init() {}

    /// A context targeting eight chunks per active logical processor.
    public static var defaultContext: Context {
        MulticoreContext.defaultContext
    }

    /// Executes synchronous body work in child tasks and joins every started task.
    @inlinable
    public static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(BodyFailure) {
        guard shape.size > 0 else { return }

        let chunkCount = min(shape.size, context.maximumTaskCount)
        let chunkSize = shape.size / chunkCount
        let largerChunkCount = shape.size % chunkCount

        // Task-group closures erase typed throws on supported compilers. Carry
        // typed failures as values and report one only after every child joins.
        let bodyFailure = await withTaskGroup(of: BodyFailure?.self) { group in
            for chunk in 0 ..< chunkCount {
                let start = chunk * chunkSize + min(chunk, largerChunkCount)
                let count = chunkSize + (chunk < largerChunkCount ? 1 : 0)
                group.addTask {
                    if Rank == 1 {
                        var index = Index<Rank>(repeating: 0)
                        for offset in start ..< start + count {
                            index[0] = offset
                            do { try body(index) }
                            catch let failure as BodyFailure { return failure }
                            catch { preconditionFailure("typed body threw an unexpected error type") }
                        }
                        return nil
                    }

                    var index = shape.delinearize(start)
                    for offset in 0 ..< count {
                        do { try body(index) }
                        catch let failure as BodyFailure { return failure }
                        catch { preconditionFailure("typed body threw an unexpected error type") }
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
            throw bodyFailure
        }
    }
}

public extension AsynchronousBackend {
    /// Selects multicore execution with the pipeline's inferred error.
    @inlinable
    static func parallel<E: Error>() -> Par<E> where Self == Par<E> {
        Par()
    }
}

/// Scheduling configuration shared by every multicore error configuration.
public struct MulticoreContext: Hashable, Sendable {
    /// The maximum number of child tasks submitted for one execution.
    ///
    /// An execution with fewer elements submits at most one task per
    /// element. The backend may submit fewer tasks after chunking the index
    /// domain.
    /// Large explicit limits can create one child task per element and incur
    /// substantial scheduling overhead; this is not a worker-thread count.
    public let maximumTaskCount: Int

    /// Creates a scheduling context.
    ///
    /// - Precondition: `maximumTaskCount` is positive.
    public init(maximumTaskCount: Int) {
        precondition(
            maximumTaskCount > 0,
            "MulticoreContext maximum task count must be positive"
        )
        self.maximumTaskCount = maximumTaskCount
    }

    /// A context targeting eight chunks per active logical processor.
    ///
    /// Extra chunks allow Swift's global executor to balance bodies whose cost
    /// varies by index. The heuristic may evolve without changing `Par`'s
    /// execution semantics.
    public static let defaultContext: MulticoreContext = {
        let processorCount = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let maximumTaskCount = processorCount > Int.max / 8
            ? Int.max
            : processorCount * 8
        return MulticoreContext(maximumTaskCount: maximumTaskCount)
    }()
}
