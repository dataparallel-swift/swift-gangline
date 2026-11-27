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
    /// Lazily folds one axis in increasing coordinate order, removing that axis.
    ///
    /// Each output starts with `initialResult` and sequentially combines every
    /// source element along `axis`. No associativity or identity is required.
    /// An empty reduced axis produces the initial result; an empty retained
    /// axis produces no outputs. The remaining axes keep their original order.
    ///
    /// The source must have positive rank, `axis` must be in `0..<Rank`, and
    /// `ResultRank` must equal `Rank - 1`. The default is the last logical axis,
    /// which need not be physically contiguous in a transformed source.
    /// Common source ranks one through three infer the result rank directly;
    /// higher ranks require result type context.
    ///
    /// Construction evaluates neither the source nor `combining`. Producing an
    /// output repeats its complete fold, propagating the first source or
    /// combining failure for that output. A terminal may evaluate different
    /// outputs concurrently, but each individual fold remains ordered.
    /// No scratch storage or backend launch is needed by this combinator.
    /// See <doc:Reductions> for composition and algorithm selection.
    @inlinable
    @inline(__always)
    func reduce<let ResultRank: Int, Result: Sendable>(
        along axis: Int = Rank - 1,
        _ initialResult: Result,
        _ combining: @Sendable @escaping (Result, Element) throws(Failure) -> Result
    ) -> Pull<ResultRank, Failure, Result> {
        _reduce(along: axis, initialResult, combining)
    }

    @inlinable
    @inline(__always) // Keep the source and combiner visible when constructing the fused producer.
    internal func _reduce<let ResultRank: Int, Result: Sendable>(
        along axis: Int,
        _ initialResult: Result,
        _ combining: @Sendable @escaping (Result, Element) throws(Failure) -> Result
    ) -> Pull<ResultRank, Failure, Result> {
        precondition(Rank > 0, "reduce(along:_:_:) requires a source with positive rank")
        precondition(ResultRank == Rank - 1, "reduce(along:_:_:) requires result rank to equal source rank minus one")
        precondition(axis >= 0 && axis < Rank, "reduce(along:_:_:) requires axis in 0..<\(Rank); received \(axis)")

        let extent = shape.extent[axis]
        let resultShape = Shape(Index<ResultRank> { resultAxis in
            shape.extent[resultAxis < axis ? resultAxis : resultAxis + 1]
        })
        return Pull<ResultRank, Failure, Result>(shape: resultShape) { resultIndex throws(Failure) in
            var sourceIndex = Index<Rank>(repeating: 0)
            for resultAxis in 0 ..< ResultRank {
                sourceIndex[resultAxis < axis ? resultAxis : resultAxis + 1] = resultIndex[resultAxis]
            }
            var result = initialResult
            for coordinate in 0 ..< extent {
                sourceIndex[axis] = coordinate
                result = try combining(result, produce(at: sourceIndex))
            }
            return result
        }
    }

    /// Lazily folds each segment along an axis, in increasing coordinate order.
    ///
    /// The result preserves rank, replacing the selected extent with the segment
    /// count. All lines along `axis` share the descriptor. Each output starts
    /// with `initialResult`; an empty range produces it without evaluating the
    /// source or combiner. Neither associativity nor an identity is required.
    ///
    /// Rank must be positive and `axis` must be in `0..<Rank`; the default is
    /// the last logical axis. Every segment must satisfy
    /// `0 <= lowerBound <= upperBound <= shape.extent[axis]`. Segment bounds
    /// are a caller obligation: this operation does not validate them. Gaps,
    /// overlaps and reordered segments are permitted.
    ///
    /// Construction evaluates no metadata, source elements or combinations.
    /// Each output first produces its range, then folds that range. Repeated
    /// production repeats this work, stopping at the first typed failure.
    /// Different outputs may execute concurrently, but each fold stays ordered.
    /// No intermediate element storage or internal backend launch is required.
    /// See <doc:Reductions> for metadata ownership and composition.
    @inlinable
    @inline(__always)
    func reduce<Result: Sendable>(
        along axis: Int = Rank - 1,
        segments: Segments<Failure>,
        _ initialResult: Result,
        _ combining: @Sendable @escaping (Result, Element) throws(Failure) -> Result
    ) -> Pull<Rank, Failure, Result> {
        precondition(Rank > 0, "reduce(along:segments:_:_:) requires a source with positive rank")
        precondition(axis >= 0 && axis < Rank, "reduce(along:segments:_:_:) requires axis in 0..<\(Rank); received \(axis)")

        var extent = shape.extent
        extent[axis] = segments.ranges.shape.size
        return Pull<Rank, Failure, Result>(shape: Shape(extent)) { resultIndex throws(Failure) in
            let range = try segments.ranges.produce(at: Index(resultIndex[axis]))
            var sourceIndex = resultIndex
            var result = initialResult
            for coordinate in range {
                sourceIndex[axis] = coordinate
                result = try combining(result, produce(at: sourceIndex))
            }
            return result
        }
    }
}

public extension Pull where Rank == 1 {
    /// Lazily folds a vector into a scalar source, in increasing coordinate order.
    ///
    /// - Warning: Each read repeats the entire serial fold, even when the
    ///   scalar is drained with a parallel backend. For a one-shot reduction
    ///   that can safely regroup its work, consider `reduceAll`.
    ///
    /// See <doc:Reductions#Reducing-a-Vector> for the trade-offs.
    @inlinable
    @inline(__always)
    func reduce<Result: Sendable>(
        along axis: Int = 0,
        _ initialResult: Result,
        _ combining: @Sendable @escaping (Result, Element) throws(Failure) -> Result
    ) -> Pull<0, Failure, Result> {
        _reduce(along: axis, initialResult, combining)
    }
}

public extension Pull where Rank == 2 {
    /// Lazily folds one matrix axis into a vector source; defaults to axis one.
    ///
    /// Shares the ordered-fold and failure contract described in <doc:Reductions>.
    @inlinable
    @inline(__always)
    func reduce<Result: Sendable>(
        along axis: Int = 1,
        _ initialResult: Result,
        _ combining: @Sendable @escaping (Result, Element) throws(Failure) -> Result
    ) -> Pull<1, Failure, Result> {
        _reduce(along: axis, initialResult, combining)
    }
}

public extension Pull where Rank == 3 {
    /// Lazily folds one volume axis into a matrix source; defaults to axis two.
    ///
    /// Shares the ordered-fold and failure contract described in <doc:Reductions>.
    @inlinable
    @inline(__always)
    func reduce<Result: Sendable>(
        along axis: Int = 2,
        _ initialResult: Result,
        _ combining: @Sendable @escaping (Result, Element) throws(Failure) -> Result
    ) -> Pull<2, Failure, Result> {
        _reduce(along: axis, initialResult, combining)
    }
}
