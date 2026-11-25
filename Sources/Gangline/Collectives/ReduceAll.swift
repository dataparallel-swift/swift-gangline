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

/// Determines operand grouping and workspace requirements for a whole-source reduction.
///
/// Strategies are semantic choices, not scheduling hints. Changing strategy or
/// chunk count can change floating-point results. Backend scheduling does not
/// change the selected grouping. See <doc:Reductions> for examples.
public enum ReduceAllStrategy: Sendable, Hashable {
    /// Combines adjacent row-major operands in a fixed tree, carrying odd operands forward.
    ///
    /// The initial result is combined once, on the left of the final tree value.
    /// Uses O(n) scratch and O(log n) intermediate backend passes.
    case tree

    /// Sequentially folds contiguous row-major chunks, then folds their partials in order.
    ///
    /// The requested count must be positive. At most `min(elementCount, chunkCount)`
    /// nonempty chunks are formed; earlier chunks receive any extra elements.
    /// Each chunk starts with its first element, not the initial result. The
    /// final fold starts with the initial result. Uses O(k) scratch and one
    /// intermediate pass for k chunks, followed by O(k) sequential final work.
    case chunked(chunkCount: Int)

    /// Returns the initialised scratch element count required for this strategy.
    ///
    /// Zero and one input elements need no scratch. The element count must be
    /// nonnegative, any chunk count positive, and the result must fit in `Int`.
    @inlinable
    public func scratchCount(for elementCount: Int) -> Int {
        switch self {
        case .tree:
            _treeReductionScratchCount(elementCount)
        case let .chunked(chunkCount):
            _chunkReductionScratchCount(elementCount, chunkCount: chunkCount)
        }
    }
}

public extension Pull where Element: Sendable {
    /// Reduces all row-major elements into a scalar sink using the selected grouping.
    ///
    /// The initial result is incorporated exactly once and need not be an
    /// identity. Empty input writes it without combining; singleton input
    /// combines it on the left with the only element. Associativity, but not
    /// commutativity, is required for regrouping to preserve a mathematical
    /// result. Evaluation may be concurrent and is not globally ordered.
    ///
    /// Scratch must be initialised, contain at least the strategy's
    /// ``ReduceAllStrategy/scratchCount(for:)`` for `shape.size`, and address
    /// disjoint slots. Scratch, source and output storage must not overlap and
    /// must remain valid through completion.
    /// No element buffers are allocated. On success each source is produced
    /// once and the sink consumed once. Scratch remains initialised after
    /// success or failure, with unspecified contents.
    ///
    /// Intermediate passes join before the next begins; all launched work joins
    /// before returning or throwing. Even empty input launches a scalar final
    /// pass. The sink is reached only after intermediate work and final combining
    /// succeed. Sink side effects are not rolled back. Producer, combining and
    /// sink errors are body failures; launch errors are backend failures. The
    /// backend policy determines the thrown type and cancellation behaviour;
    /// this terminal adds no cancellation checks between passes.
    ///
    /// The default uses a fixed 32 chunks, not an adaptive processor count.
    /// See <doc:Reductions> for strategy selection and final-sink fusion.
    @inlinable
    @inline(__always) // Expose a statically selected algorithm before specializing its endpoints.
    func reduceAll<B: Backend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        strategy: ReduceAllStrategy = .chunked(chunkCount: 32),
        using backend: B,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where B.BodyFailure == Failure {
        switch strategy {
        case .tree:
            try await _reduceAllTree(initialResult, combining, into: output, scratch: scratch, using: backend, with: context)
        case let .chunked(chunkCount):
            try await _reduceAllChunked(
                initialResult, combining, into: output, scratch: scratch,
                chunkCount: chunkCount, using: backend, with: context
            )
        }
    }

    /// Synchronous whole-source reduction using the selected grouping and backend.
    ///
    /// Specialisation of ``reduceAll(_:_:into:scratch:strategy:using:with:)-2nv2a``
    /// with the same grouping, scratch and failure contract.
    @inlinable
    @inline(__always)
    func reduceAll<B: SynchronousBackend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        strategy: ReduceAllStrategy = .chunked(chunkCount: 32),
        using backend: B,
        with context: B.Context = B.defaultContext
    ) throws(B.Failure) where B.BodyFailure == Failure {
        switch strategy {
        case .tree:
            try _reduceAllTree(initialResult, combining, into: output, scratch: scratch, using: backend, with: context)
        case let .chunked(chunkCount):
            try _reduceAllChunked(
                initialResult, combining, into: output, scratch: scratch,
                chunkCount: chunkCount, using: backend, with: context
            )
        }
    }
}
