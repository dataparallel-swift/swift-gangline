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
    /// are backend failures. The selected backend policy determines the thrown type.
    /// Cancellation follows the backend contract without an additional check
    /// between passes. See <doc:Reductions> for grouping and sink-fusion examples.
    @inlinable
    func reduceTree<B: Backend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where B.BodyFailure == Failure {
        let requiredScratchCount = treeReductionScratchCount(shape.size)
        precondition(
            scratch.shape.size >= requiredScratchCount,
            "tree reduction requires at least \(requiredScratchCount) scratch elements; " +
                "received \(scratch.shape.size)"
        )

        var currentCount = shape.size
        var inputOffset = 0
        var scratchOffset = 0

        // Each level writes a fresh region. A completed terminal publishes it
        // before the next pass reads it; all scratch slots stay initialized.
        while currentCount > 1 {
            let nextCount = currentCount / 2 + currentCount % 2
            let inputCount = currentCount
            let sourceOffset = inputOffset
            let destinationOffset = scratchOffset
            let isFirstLevel = scratchOffset == 0
            try await B.parallelFor(Shape(nextCount), with: context) { index throws(Failure) in
                let firstOffset = index[0] * 2
                var value: Element
                if isFirstLevel {
                    value = try _produceLinear(at: firstOffset)
                    if firstOffset + 1 < inputCount {
                        value = try combining(value, _produceLinear(at: firstOffset + 1))
                    }
                } else {
                    value = scratch.source.produce(at: Index([sourceOffset + firstOffset]))
                    if firstOffset + 1 < inputCount {
                        value = try combining(value, scratch.source.produce(at: Index([sourceOffset + firstOffset + 1])))
                    }
                }
                scratch.sink.consume(value, at: Index([destinationOffset + index[0]]))
            }
            inputOffset = scratchOffset
            currentCount = nextCount
            scratchOffset += nextCount
        }

        let finalOffset = inputOffset
        try await B.parallelFor(Shape(), with: context) { index throws(Failure) in
            var result = initialResult
            if shape.size > 1 {
                result = try combining(result, scratch.source.produce(at: Index([finalOffset])))
            } else if shape.size == 1 {
                result = try combining(result, _produceLinear(at: 0))
            }
            try output.consume(result, at: index)
        }
    }

    /// Synchronous execution using the selected backend.
    ///
    /// Shares the scratch and failure contract of ``reduceTree(_:_:into:scratch:using:with:)-69erz``.
    @inlinable
    func reduceTree<B: SynchronousBackend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) throws(B.Failure) where B.BodyFailure == Failure {
        let requiredScratchCount = treeReductionScratchCount(shape.size)
        precondition(
            scratch.shape.size >= requiredScratchCount,
            "tree reduction requires at least \(requiredScratchCount) scratch elements; " +
                "received \(scratch.shape.size)"
        )

        var currentCount = shape.size
        var inputOffset = 0
        var scratchOffset = 0

        // Each level writes a fresh region. A completed terminal publishes it
        // before the next pass reads it; all scratch slots stay initialized.
        while currentCount > 1 {
            let nextCount = currentCount / 2 + currentCount % 2
            let inputCount = currentCount
            let sourceOffset = inputOffset
            let destinationOffset = scratchOffset
            let isFirstLevel = scratchOffset == 0
            try B.parallelFor(Shape(nextCount), with: context) { index throws(Failure) in
                let firstOffset = index[0] * 2
                var value: Element
                if isFirstLevel {
                    value = try _produceLinear(at: firstOffset)
                    if firstOffset + 1 < inputCount {
                        value = try combining(value, _produceLinear(at: firstOffset + 1))
                    }
                } else {
                    value = scratch.source.produce(at: Index([sourceOffset + firstOffset]))
                    if firstOffset + 1 < inputCount {
                        value = try combining(value, scratch.source.produce(at: Index([sourceOffset + firstOffset + 1])))
                    }
                }
                scratch.sink.consume(value, at: Index([destinationOffset + index[0]]))
            }
            inputOffset = scratchOffset
            currentCount = nextCount
            scratchOffset += nextCount
        }

        let finalOffset = inputOffset
        try B.parallelFor(Shape(), with: context) { index throws(Failure) in
            var result = initialResult
            if shape.size > 1 {
                result = try combining(result, scratch.source.produce(at: Index([finalOffset])))
            } else if shape.size == 1 {
                result = try combining(result, _produceLinear(at: 0))
            }
            try output.consume(result, at: index)
        }
    }

    @inlinable
    internal func _produceLinear(at offset: Int) throws(Failure) -> Element {
        // Collective loops supply an in-domain offset; avoid rank-one remainder work.
        if Rank == 1 {
            var index = Index<Rank>(repeating: 0)
            index[0] = offset
            return try produce(at: index)
        }
        return try produce(at: shape.delinearize(offset))
    }
}
