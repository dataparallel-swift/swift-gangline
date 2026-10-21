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

/// Returns the initialized scratch element count required by a tree reduction.
///
/// Zero and one input elements require no scratch. The count includes a separate
/// region for every intermediate level, including odd elements carried forward.
/// Negative counts or a result that cannot fit in Int trap.
@inlinable
public func treeReductionScratchCount(_ elementCount: Int) -> Int {
    precondition(elementCount >= 0, "tree reduction element count must be non-negative")
    var levelCount = elementCount
    var scratchCount = 0
    while levelCount > 1 {
        levelCount = levelCount / 2 + levelCount % 2
        let next = scratchCount.addingReportingOverflow(levelCount)
        precondition(!next.overflow, "tree reduction scratch count must fit in Int")
        scratchCount = next.partialValue
    }
    return scratchCount
}

public extension Pull where Element: Sendable {
    @inlinable
    internal func _reduceTree<B: Backend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        using _: B.Type,
        with context: B.Context
    ) async throws(ExecutionError<Failure, B.Failure>) {
        let requiredScratchCount = treeReductionScratchCount(shape.size)
        precondition(
            scratch.shape.size >= requiredScratchCount,
            "tree reduction requires at least \(requiredScratchCount) scratch elements; " +
                "received \(scratch.shape.size)"
        )

        var current = flatten()
        var currentCount = current.shape.size
        var scratchOffset = 0

        // Each level writes a fresh region. A completed terminal publishes it
        // before the next pass reads it; all scratch slots stay initialized.
        while currentCount > 1 {
            let nextCount = currentCount / 2 + currentCount % 2
            let input = current
            let inputCount = currentCount
            let next = Pull<1, Failure, Element>(shape: Shape([nextCount])) {
                (index: Index<1>) throws(Failure) -> Element in
                let firstOffset = index[0] * 2
                let first = try input.produce(at: [firstOffset])
                guard firstOffset + 1 < inputCount else {
                    return first
                }
                let second = try input.produce(at: [firstOffset + 1])
                return try combining(first, second)
            }
            let destination = scratch.sink
                .shifted(by: scratchOffset, count: nextCount)
                .setFailureType(to: Failure.self)
            try await destination.drain(from: next, using: B.self, with: context)

            current = scratch.source
                .slice(scratchOffset ..< scratchOffset + nextCount)
                .setFailureType(to: Failure.self)
            currentCount = nextCount
            scratchOffset += nextCount
        }

        let finalInput = current
        let hasResult = currentCount == 1
        let result = Pull<0, Failure, Element>(shape: Shape([])) { _ throws(Failure) in
            guard hasResult else {
                return initialResult
            }
            return try combining(initialResult, finalInput.produce(at: [0]))
        }
        try await output.drain(from: result, using: B.self, with: context)
    }

    /// Reduces row-major elements with a fixed adjacent-pair tree into a scalar sink.
    ///
    /// Each level combines adjacent operands from left to right and carries an
    /// odd final operand forward. The initial result is combined once, on the
    /// left of the final tree value; empty input writes it without combining.
    /// Unlike a sequential left fold, this changes parenthesization. Associativity
    /// is needed for regrouping to preserve a mathematical result, but commutativity
    /// is not. Evaluation may be concurrent and is not globally ordered.
    ///
    /// Scratch must be initialized, have at least
    /// ``treeReductionScratchCount(_:)`` elements, and address disjoint slots.
    /// Scratch, source storage and output storage must not overlap. All storage
    /// must remain valid through completion; this operation does not allocate
    /// element storage or extend borrowed storage lifetimes.
    ///
    /// On success, each source index is produced once and the scalar sink is
    /// consumed once. Scratch remains initialized after success or failure, but
    /// its contents are unspecified. Intermediate passes join before the next
    /// begins; all launched work joins before this call returns or throws.
    /// The output is reached only after intermediate passes succeed. A failing
    /// output sink may already have performed side effects; no rollback occurs.
    ///
    /// Producer, combining and output errors are body failures; launch errors
    /// are backend failures. Constrained overloads remove impossible channels.
    /// Cancellation follows the backend contract without an additional check
    /// between passes. See <doc:Reductions> for grouping and sink-fusion examples.
    @inlinable
    func reduceTree<B: Backend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(ExecutionError<Failure, B.Failure>) {
        try await _reduceTree(initialResult, combining, into: output, scratch: scratch, using: B.self, with: context)
    }

    /// Reduces using a backend that cannot fail independently.
    ///
    /// Specialisation of ``reduceTree(_:_:into:scratch:using:with:)-5shee``.
    @inlinable
    func reduceTree<B: Backend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(Failure) where B.Failure == Never {
        try await _rethrowBody { () async throws(ExecutionError<Failure, Never>) in
            try await _reduceTree(initialResult, combining, into: output, scratch: scratch, using: B.self, with: context)
        }
    }

    /// Reduces nonthrowing input using a potentially failing backend.
    ///
    /// Specialisation of ``reduceTree(_:_:into:scratch:using:with:)-5shee``.
    @inlinable
    func reduceTree<B: Backend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where Failure == Never {
        try await _rethrowBackend { () async throws(ExecutionError<Never, B.Failure>) in
            try await _reduceTree(initialResult, combining, into: output, scratch: scratch, using: B.self, with: context)
        }
    }

    /// Reduces nonthrowing input using a nonthrowing backend.
    ///
    /// Specialisation of ``reduceTree(_:_:into:scratch:using:with:)-5shee``.
    @inlinable
    func reduceTree<B: Backend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async where Failure == Never, B.Failure == Never {
        await _rethrowNever { () async throws(ExecutionError<Never, Never>) in
            try await _reduceTree(initialResult, combining, into: output, scratch: scratch, using: B.self, with: context)
        }
    }
}
