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

/// Returns the initialised scratch element count required by a tree reduction.
///
/// Zero and one input elements require no scratch. The count includes a separate
/// region for every intermediate level, including odd elements carried forward.
/// Negative counts or a result that cannot fit in Int trap.
@inlinable
func _treeReductionScratchCount(_ elementCount: Int) -> Int {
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

extension Pull where Element: Sendable {
    @inlinable
    func _reduceAllTree<B: Backend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where B.BodyFailure == Failure {
        let requiredScratchCount = _treeReductionScratchCount(shape.size)
        precondition(
            scratch.shape.size >= requiredScratchCount,
            "tree reduction requires at least \(requiredScratchCount) scratch elements; " +
                "received \(scratch.shape.size)"
        )

        var currentCount = shape.size
        var inputOffset = 0
        var scratchOffset = 0

        // Each level writes a fresh region. A completed terminal publishes it
        // before the next pass reads it; all scratch slots stay initialised.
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

    @inlinable
    func _reduceAllTree<B: SynchronousBackend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) throws(B.Failure) where B.BodyFailure == Failure {
        let requiredScratchCount = _treeReductionScratchCount(shape.size)
        precondition(
            scratch.shape.size >= requiredScratchCount,
            "tree reduction requires at least \(requiredScratchCount) scratch elements; " +
                "received \(scratch.shape.size)"
        )

        var currentCount = shape.size
        var inputOffset = 0
        var scratchOffset = 0

        // Each level writes a fresh region. A completed terminal publishes it
        // before the next pass reads it; all scratch slots stay initialised.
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
    func _produceLinear(at offset: Int) throws(Failure) -> Element {
        // Collective loops supply an in-domain offset; avoid rank-one remainder work.
        if Rank == 1 {
            var index = Index<Rank>(repeating: 0)
            index[0] = offset
            return try produce(at: index)
        }
        return try produce(at: shape.delinearize(offset))
    }
}
