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

/// Returns the initialized scratch element count required by a chunked reduction.
///
/// Zero and one input elements require no scratch. Otherwise, one slot is needed
/// per nonempty chunk, up to `min(elementCount, chunkCount)`.
/// The element count must be nonnegative and the requested chunk count positive.
@inlinable
func _chunkReductionScratchCount(_ elementCount: Int, chunkCount: Int) -> Int {
    precondition(elementCount >= 0, "chunk reduction element count must be non-negative")
    precondition(chunkCount > 0, "chunk reduction chunk count must be positive")
    return elementCount > 1 ? min(elementCount, chunkCount) : 0
}

extension Pull where Element: Sendable {
    @inlinable
    func _reduceAllChunked<B: Backend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        chunkCount: Int,
        using _: B,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where B.BodyFailure == Failure {
        let required = _chunkReductionScratchCount(shape.size, chunkCount: chunkCount)
        precondition(
            scratch.shape.size >= required,
            "chunk reduction requires at least \(required) scratch elements; received \(scratch.shape.size)"
        )
        if required > 0 {
            let size = shape.size / required
            let remainder = shape.size % required
            try await B.parallelFor(Shape(required), with: context) { index throws(Failure) in
                let chunk = index[0]
                // Quotient/remainder partitioning stays in bounds even at Int.max.
                let start = chunk * size + min(chunk, remainder)
                let end = start + size + (chunk < remainder ? 1 : 0)
                var sourceIndex = shape.delinearize(start)
                var partial = try produce(at: sourceIndex)
                for offset in start + 1 ..< end {
                    if Rank == 1 {
                        sourceIndex[0] = offset
                    } else {
                        sourceIndex = shape.delinearize(offset)
                    }
                    partial = try combining(partial, produce(at: sourceIndex))
                }
                scratch.sink.consume(partial, at: index)
            }
        }
        try await B.parallelFor(Shape(), with: context) { index throws(Failure) in
            var result = initialResult
            if required > 0 {
                for offset in 0 ..< required {
                    result = try combining(result, scratch.source.produce(at: Index([offset])))
                }
            } else if shape.size == 1 {
                result = try combining(result, produce(at: shape.delinearize(0)))
            }
            try output.consume(result, at: index)
        }
    }

    @inlinable
    func _reduceAllChunked<B: SynchronousBackend>(
        _ initialResult: Element,
        _ combining: @Sendable @escaping (Element, Element) throws(Failure) -> Element,
        into output: Push<0, Failure, Element>,
        scratch: MutableStorageView<1, Element>,
        chunkCount: Int,
        using _: B,
        with context: B.Context = B.defaultContext
    ) throws(B.Failure) where B.BodyFailure == Failure {
        let required = _chunkReductionScratchCount(shape.size, chunkCount: chunkCount)
        precondition(
            scratch.shape.size >= required,
            "chunk reduction requires at least \(required) scratch elements; received \(scratch.shape.size)"
        )
        if required > 0 {
            let size = shape.size / required
            let remainder = shape.size % required
            try B.parallelFor(Shape(required), with: context) { index throws(Failure) in
                let chunk = index[0]
                let start = chunk * size + min(chunk, remainder)
                let end = start + size + (chunk < remainder ? 1 : 0)
                var sourceIndex = shape.delinearize(start)
                var partial = try produce(at: sourceIndex)
                for offset in start + 1 ..< end {
                    if Rank == 1 {
                        sourceIndex[0] = offset
                    } else {
                        sourceIndex = shape.delinearize(offset)
                    }
                    partial = try combining(partial, produce(at: sourceIndex))
                }
                scratch.sink.consume(partial, at: index)
            }
        }
        try B.parallelFor(Shape(), with: context) { index throws(Failure) in
            var result = initialResult
            if required > 0 {
                for offset in 0 ..< required {
                    result = try combining(result, scratch.source.produce(at: Index([offset])))
                }
            } else if shape.size == 1 {
                result = try combining(result, produce(at: shape.delinearize(0)))
            }
            try output.consume(result, at: index)
        }
    }
}
