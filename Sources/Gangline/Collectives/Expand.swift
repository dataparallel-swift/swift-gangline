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

public extension Pull {
    /// Lazily repeats each segment value over its range along an axis.
    ///
    /// The result preserves rank and replaces the selected extent with `extent`.
    /// All lines along `axis` share the offsets, and the axis defaults to the
    /// last logical axis. The source must have positive rank.
    ///
    /// Supply one more offset than the source extent along `axis`. Offsets must
    /// be nondecreasing, start at zero and end at `extent`. These content
    /// requirements are not checked. Repeated offsets describe empty segments,
    /// whose values are never evaluated. Zero segments require zero extent.
    ///
    /// Construction reads no offsets or values and allocates no intermediate
    /// buffers. Each output binary-searches the interior offsets and produces
    /// its owning segment's value once. Producing another output in the same
    /// segment repeats the lookup and value production; neither is cached.
    /// A lookup failure stops before producing a value. The two input Pulls
    /// keep their existing ownership and concurrent access requirements.
    /// See <doc:Reductions> for composition and lookup trade-offs.
    @inlinable
    @inline(__always)
    func expand(
        along axis: Int = Rank - 1,
        offsets: Pull<1, Failure, Int>,
        to extent: Int
    ) -> Pull<Rank, Failure, Element> {
        let segmentCount = _expansionSegmentCount(along: axis, offsetCount: offsets.shape.size)
        precondition(extent >= 0, "expand result extent must be non-negative; received \(extent)")
        precondition(segmentCount > 0 || extent == 0, "expand with zero segments requires zero result extent")

        var resultExtent = shape.extent
        resultExtent[axis] = extent
        return Pull(shape: Shape(resultExtent)) { resultIndex throws(Failure) in
            let coordinate = resultIndex[axis]
            // The endpoint contract brackets every valid coordinate. Find the
            // rightmost start at or below it, skipping repeated boundaries.
            var lower = 0
            var upper = segmentCount
            while upper - lower > 1 {
                let middle = lower + (upper - lower) / 2
                if try offsets.produce(at: Index(middle)) <= coordinate {
                    lower = middle
                } else {
                    upper = middle
                }
            }
            var sourceIndex = resultIndex
            sourceIndex[axis] = lower
            return try produce(at: sourceIndex)
        }
    }

    /// Writes each segment value across its range along an axis.
    ///
    /// The sink must match the source on every other axis. On `axis`, it
    /// supplies the expanded extent. The source must have positive rank;
    /// by default the last logical axis is expanded.
    ///
    /// Supply one more offset than segments. Offsets must be nondecreasing
    /// from zero to the sink's expanded extent. Zero segments require zero
    /// expanded extent. The terminal does not validate offset contents.
    ///
    /// One backend invocation per segment per line reads the lower then the
    /// upper boundary, including the first and last offsets. Empty ranges
    /// produce no value and write nothing. A nonempty range produces its value
    /// once and passes it to the sink in increasing axis order, without
    /// intermediate buffers. Invocations may run concurrently and out of order;
    /// the caller must ensure their sink writes and source reads do not conflict.
    ///
    /// Offsets, source and sink errors are body failures; the enclosing backend
    /// determines error representation and joins all started invocations before
    /// returning or throwing. On failure, earlier writes are not rolled back.
    /// See <doc:Reductions> for the trade-off with lazy expansion.
    @inlinable
    @inline(__always)
    func expand<B: Backend>(
        along axis: Int = Rank - 1,
        offsets: Pull<1, Failure, Int>,
        into output: Push<Rank, Failure, Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where B.BodyFailure == Failure {
        _validateExpansion(along: axis, offsetCount: offsets.shape.size, outputShape: output.shape)
        try await B.parallelFor(shape, with: context) { index throws(Failure) in
            try _writeSegment(at: index, along: axis, offsets: offsets, into: output)
        }
    }

    /// Synchronous expansion using the selected backend.
    ///
    /// Shares the partition, evaluation and failure contract of
    /// ``expand(along:offsets:into:using:with:)-4l9rb``.
    @inlinable
    @inline(__always)
    func expand<B: SynchronousBackend>(
        along axis: Int = Rank - 1,
        offsets: Pull<1, Failure, Int>,
        into output: Push<Rank, Failure, Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) throws(B.Failure) where B.BodyFailure == Failure {
        _validateExpansion(along: axis, offsetCount: offsets.shape.size, outputShape: output.shape)
        try B.parallelFor(shape, with: context) { index throws(Failure) in
            try _writeSegment(at: index, along: axis, offsets: offsets, into: output)
        }
    }
}

extension Pull {
    @inlinable
    @inline(__always)
    func _expansionSegmentCount(along axis: Int, offsetCount: Int) -> Int {
        precondition(Rank > 0, "expand requires a source with positive rank")
        precondition(axis >= 0 && axis < Rank, "expand axis must be in 0..<\(Rank); received \(axis)")
        let segmentCount = shape.extent[axis]
        precondition(
            offsetCount > 0 && offsetCount - 1 == segmentCount,
            "expand requires one more offset than segments; received \(offsetCount) offsets for \(segmentCount) segments"
        )
        return segmentCount
    }

    @inlinable
    @inline(__always)
    func _validateExpansion(along axis: Int, offsetCount: Int, outputShape: Shape<Rank>) {
        let segmentCount = _expansionSegmentCount(along: axis, offsetCount: offsetCount)
        precondition(segmentCount > 0 || outputShape.extent[axis] == 0, "expand with zero segments requires zero result extent")
        for dimension in 0 ..< Rank where dimension != axis {
            precondition(
                shape.extent[dimension] == outputShape.extent[dimension],
                "expand requires matching source and sink extents outside axis \(axis); " +
                    "dimension \(dimension) differs (source: \(shape), sink: \(outputShape))"
            )
        }
    }

    @inlinable
    @inline(__always)
    func _writeSegment(
        at index: Index<Rank>,
        along axis: Int,
        offsets: Pull<1, Failure, Int>,
        into output: Push<Rank, Failure, Element>
    ) throws(Failure) {
        let segment = index[axis]
        let lower = try offsets.produce(at: Index(segment))
        let upper = try offsets.produce(at: Index(segment + 1))
        guard lower < upper else { return }

        let value = try produce(at: index)
        var destination = index
        for coordinate in lower ..< upper {
            destination[axis] = coordinate
            try output.consume(value, at: destination)
        }
    }
}
