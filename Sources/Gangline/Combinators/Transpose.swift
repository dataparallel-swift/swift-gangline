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

@inlinable
func transposedShape<let Rank: Int>(
    _ shape: Shape<Rank>,
    axes: InlineArray<Rank, Int>
) -> Shape<Rank> {
    var seen = Index<Rank>(repeating: 0)
    var extent = shape.extent
    for resultAxis in 0 ..< Rank {
        let sourceAxis = axes[resultAxis]
        precondition(
            sourceAxis >= 0 && sourceAxis < Rank,
            "transposed axes must be within the rank"
        )
        precondition(
            seen[sourceAxis] == 0,
            "transposed axes must form a permutation"
        )
        seen[sourceAxis] = 1
        extent[resultAxis] = shape.extent[sourceAxis]
    }
    return Shape(extent)
}

public extension Pull {
    /// Returns a lazy view with its axes permuted.
    ///
    /// `axes[j]` selects the underlying axis represented by view axis `j`:
    /// `underlyingIndex[axes[j]] = viewIndex[j]` and
    /// `view.shape[j] = shape[axes[j]]`. Every underlying axis must appear
    /// exactly once. Pull and Push views use the same axis convention.
    @inlinable
    func transposed(axes: InlineArray<Rank, Int>) -> Pull<Rank, Failure, Element> {
        let resultShape = transposedShape(shape, axes: axes)
        return Pull<Rank, Failure, Element>(shape: resultShape) { resultIndex throws(Failure) in
            var sourceIndex = Index<Rank>(repeating: 0)
            for resultAxis in 0 ..< Rank {
                sourceIndex[axes[resultAxis]] = resultIndex[resultAxis]
            }
            return try produce(at: sourceIndex)
        }
    }
}

public extension Pull where Rank == 2 {
    /// Returns the matrix transpose of this source.
    @inlinable
    func transposed() -> Pull<2, Failure, Element> {
        transposed(axes: [1, 0])
    }
}

public extension Push {
    /// Returns a lazy sink view with its axes permuted.
    ///
    /// `axes[j]` selects the underlying axis represented by view axis `j`:
    /// `underlyingIndex[axes[j]] = viewIndex[j]` and
    /// `view.shape[j] = shape[axes[j]]`. Every underlying axis must appear
    /// exactly once. Pull and Push views use the same axis convention.
    @inlinable
    func transposed(axes: InlineArray<Rank, Int>) -> Push<Rank, Failure, Element> {
        let sourceShape = transposedShape(shape, axes: axes)
        return Push<Rank, Failure, Element>(shape: sourceShape) { sourceIndex, element throws(Failure) in
            var destinationIndex = Index<Rank>(repeating: 0)
            for sourceAxis in 0 ..< Rank {
                destinationIndex[axes[sourceAxis]] = sourceIndex[sourceAxis]
            }
            try consume(element, at: destinationIndex)
        }
    }
}

public extension Push where Rank == 2 {
    /// Returns the matrix transpose of this sink.
    @inlinable
    func transposed() -> Push<2, Failure, Element> {
        transposed(axes: [1, 0])
    }
}

/// Returns a lazy view of `source` with its axes permuted.
///
/// `axes[j]` selects the underlying axis represented by view axis `j`, as in
/// ``Pull/transposed(axes:)``.
@inlinable
public func transpose<let Rank: Int, Failure: Error, Element>(
    _ source: Pull<Rank, Failure, Element>,
    axes: InlineArray<Rank, Int>
) -> Pull<Rank, Failure, Element> {
    source.transposed(axes: axes)
}

/// Returns the matrix transpose of `source`.
@inlinable
public func transpose<Failure: Error, Element>(
    _ source: Pull<2, Failure, Element>
) -> Pull<2, Failure, Element> {
    source.transposed()
}

/// Returns a lazy view of `sink` with its axes permuted.
///
/// `axes[j]` selects the underlying axis represented by view axis `j`, as in
/// ``Push/transposed(axes:)``.
@inlinable
public func transpose<let Rank: Int, Failure: Error, Element>(
    _ sink: Push<Rank, Failure, Element>,
    axes: InlineArray<Rank, Int>
) -> Push<Rank, Failure, Element> {
    sink.transposed(axes: axes)
}

/// Returns the matrix transpose of `sink`.
@inlinable
public func transpose<Failure: Error, Element>(
    _ sink: Push<2, Failure, Element>
) -> Push<2, Failure, Element> {
    sink.transposed()
}
