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
func concatenatedShape<let Rank: Int>(
    _ a: Shape<Rank>,
    _ b: Shape<Rank>,
    along axis: Int
) -> Shape<Rank> {
    precondition(axis >= 0 && axis < Rank, "concatenation axis must be within the rank")
    for dimension in 0 ..< Rank where dimension != axis {
        precondition(
            a.extent[dimension] == b.extent[dimension],
            "concatenated shapes must match outside the selected axis"
        )
    }

    let combined = a.extent[axis].addingReportingOverflow(b.extent[axis])
    precondition(!combined.overflow, "concatenated extent must fit in Int")
    var extent = a.extent
    extent[axis] = combined.partialValue
    return Shape(extent)
}

/// Lazily concatenates two sources along `axis`.
///
/// Each index reads from exactly one source: the leading region reads from
/// `a`, and the trailing region reads from `b` with its index rebased on `axis`.
///
/// - Precondition: `axis` is in the range `0 ..< Rank`, and the extents match
///   on all other axes. Both the combined extent and the resulting shape's
///   element count must fit in `Int`.
@inlinable
@inline(__always) // Keep the routed producer visible to the draining caller.
public func concat<let Rank: Int, Failure: Error, Element>(
    _ a: Pull<Rank, Failure, Element>,
    _ b: Pull<Rank, Failure, Element>,
    along axis: Int
) -> Pull<Rank, Failure, Element> {
    let resultShape = concatenatedShape(a.shape, b.shape, along: axis)
    let aExtent = a.shape.extent[axis]
    return Pull<Rank, Failure, Element>(shape: resultShape) { index throws(Failure) in
        if index[axis] < aExtent {
            return try a.produce(at: index)
        }
        var bIndex = index
        bIndex[axis] -= aExtent
        return try b.produce(at: bIndex)
    }
}

/// Lazily reads from `a` followed by `b`.
///
/// - Precondition: The combined extent must fit in `Int`.
@inlinable
@inline(__always)
public func concat<Failure: Error, Element>(
    _ a: Pull<1, Failure, Element>,
    _ b: Pull<1, Failure, Element>
) -> Pull<1, Failure, Element> {
    concat(a, b, along: 0)
}

/// Combines two sinks into one sink routed along `axis`.
///
/// Each value goes to exactly one sink: the leading region routes to `a`, and
/// the trailing region routes to `b` with its index rebased on `axis`.
///
/// - Precondition: `axis` is in the range `0 ..< Rank`, and the extents match
///   on all other axes. Both the combined extent and the resulting shape's
///   element count must fit in `Int`.
@inlinable
@inline(__always) // Keep the routed consumer visible to the draining caller.
public func concat<let Rank: Int, Failure: Error, Element>(
    _ a: Push<Rank, Failure, Element>,
    _ b: Push<Rank, Failure, Element>,
    along axis: Int
) -> Push<Rank, Failure, Element> {
    let resultShape = concatenatedShape(a.shape, b.shape, along: axis)
    let aExtent = a.shape.extent[axis]
    return Push<Rank, Failure, Element>(shape: resultShape) { index, element throws(Failure) in
        if index[axis] < aExtent {
            try a.consume(element, at: index)
        } else {
            var bIndex = index
            bIndex[axis] -= aExtent
            try b.consume(element, at: bIndex)
        }
    }
}

/// Routes the first `a.shape.size` indices to `a` and the rest to `b`.
///
/// - Precondition: The combined extent must fit in `Int`.
@inlinable
@inline(__always)
public func concat<Failure: Error, Element>(
    _ a: Push<1, Failure, Element>,
    _ b: Push<1, Failure, Element>
) -> Push<1, Failure, Element> {
    concat(a, b, along: 0)
}

public extension Pull {
    /// Splits this source into the regions below and above `position` on `axis`.
    ///
    /// The result views are disjoint and together cover this source's full
    /// shape.
    @inlinable
    @inline(__always)
    func split(
        along axis: Int,
        at position: Int
    ) -> (lower: Pull<Rank, Failure, Element>, upper: Pull<Rank, Failure, Element>) {
        precondition(axis >= 0 && axis < Rank, "split axis must be within the rank")
        precondition(
            position >= 0 && position <= shape.extent[axis],
            "split position must be within the selected extent"
        )

        var lowerExtent = shape.extent
        lowerExtent[axis] = position

        var upperExtent = shape.extent
        upperExtent[axis] -= position

        var upperOffset = Index<Rank>(repeating: 0)
        upperOffset[axis] = position

        return (
            slice(from: Index<Rank>(repeating: 0), shape: Shape(lowerExtent)),
            slice(from: upperOffset, shape: Shape(upperExtent))
        )
    }
}

public extension Pull where Rank == 1 {
    /// Splits this one-dimensional source at `position`.
    @inlinable
    @inline(__always)
    func split(
        at position: Int
    ) -> (left: Pull<1, Failure, Element>, right: Pull<1, Failure, Element>) {
        let parts = split(along: 0, at: position)
        return (parts.lower, parts.upper)
    }
}

public extension Push {
    /// Splits this sink into the regions below and above `position` on `axis`.
    ///
    /// The result views are disjoint and together cover this sink's full shape.
    @inlinable
    @inline(__always)
    func split(
        along axis: Int,
        at position: Int
    ) -> (lower: Push<Rank, Failure, Element>, upper: Push<Rank, Failure, Element>) {
        precondition(axis >= 0 && axis < Rank, "split axis must be within the rank")
        precondition(
            position >= 0 && position <= shape.extent[axis],
            "split position must be within the selected extent"
        )

        var lowerExtent = shape.extent
        lowerExtent[axis] = position

        var upperExtent = shape.extent
        upperExtent[axis] -= position

        var upperOffset = Index<Rank>(repeating: 0)
        upperOffset[axis] = position

        return (
            shifted(by: Index<Rank>(repeating: 0), shape: Shape(lowerExtent)),
            shifted(by: upperOffset, shape: Shape(upperExtent))
        )
    }
}

public extension Push where Rank == 1 {
    /// Splits this one-dimensional sink at `position`.
    @inlinable
    @inline(__always)
    func split(
        at position: Int
    ) -> (left: Push<1, Failure, Element>, right: Push<1, Failure, Element>) {
        let parts = split(along: 0, at: position)
        return (parts.lower, parts.upper)
    }
}
