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
    /// Returns a lazy rectangular view starting at `origin` with `shape`.
    ///
    /// The origin and complete result shape must be within this source's shape.
    /// Each result index is translated by `origin` before producing this source.
    @inlinable
    @inline(__always) // Keep the routed producer visible to the draining caller.
    func slice(from origin: Index<Rank>, shape resultShape: Shape<Rank>) -> Pull<Rank, Failure, Element> {
        for dimension in 0 ..< Rank {
            precondition(origin[dimension] >= 0, "slice origin must be non-negative")
            precondition(
                origin[dimension] <= shape.extent[dimension]
                    && resultShape.extent[dimension] <= shape.extent[dimension] - origin[dimension],
                "slice must be within the source shape"
            )
        }

        return Pull<Rank, Failure, Element>(shape: resultShape) {
            (index: Index<Rank>) throws(Failure) -> Element in
            var sourceIndex = index
            for dimension in 0 ..< Rank {
                sourceIndex[dimension] += origin[dimension]
            }
            return try produce(at: sourceIndex)
        }
    }
}

public extension Pull where Rank == 1 {
    /// Returns a lazy view of a one-dimensional range.
    ///
    /// The resolved range must be within this source's extent. Partial ranges
    /// are resolved relative to `0 ..< shape.extent[0]`.
    @inlinable
    @inline(__always)
    func slice<Bounds: RangeExpression>(
        _ bounds: Bounds
    ) -> Pull<1, Failure, Element> where Bounds.Bound == Int {
        let range = bounds.relative(to: 0 ..< shape.extent[0])
        precondition(
            range.lowerBound >= 0 && range.upperBound <= shape.extent[0],
            "slice range must be within the source shape"
        )
        return slice(from: Index([range.lowerBound]), shape: Shape(range.count))
    }
}

public extension Push {
    /// Returns a sink view shifted into a rectangular region of this sink.
    ///
    /// The offset and complete result shape must be within this sink's shape.
    /// Each result index is translated by `offset` before this sink consumes it.
    @inlinable
    @inline(__always) // Keep the routed consumer visible to the draining caller.
    func shifted(by offset: Index<Rank>, shape resultShape: Shape<Rank>) -> Push<Rank, Failure, Element> {
        for dimension in 0 ..< Rank {
            precondition(offset[dimension] >= 0, "sink offset must be non-negative")
            precondition(
                offset[dimension] <= shape.extent[dimension]
                    && resultShape.extent[dimension] <= shape.extent[dimension] - offset[dimension],
                "shifted sink must be within the destination shape"
            )
        }

        return Push<Rank, Failure, Element>(shape: resultShape) {
            (index: Index<Rank>, element: Element) throws(Failure) in
            var destinationIndex = index
            for dimension in 0 ..< Rank {
                destinationIndex[dimension] += offset[dimension]
            }
            try consume(element, at: destinationIndex)
        }
    }
}

public extension Push where Rank == 1 {
    /// Returns a one-dimensional sink shifted by `offset` with `count` elements.
    @inlinable
    @inline(__always)
    func shifted(by offset: Int, count: Int) -> Push<1, Failure, Element> {
        precondition(count >= 0, "shifted sink count must be non-negative")
        return shifted(by: Index([offset]), shape: Shape(count))
    }
}
