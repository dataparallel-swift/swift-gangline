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
    /// Returns a lazy view broadcast to `resultShape`.
    ///
    /// Source axes align with the trailing result axes. A source extent must
    /// equal its aligned result extent or be one; leading result axes and
    /// singleton source axes replicate values.
    @inlinable
    @inline(__always) // Keep the routed producer visible to the draining caller.
    func broadcast<let ResultRank: Int>(
        to resultShape: Shape<ResultRank>
    ) -> Pull<ResultRank, Failure, Element> {
        precondition(
            ResultRank >= Rank,
            "broadcast result rank must be at least the source rank"
        )
        let leadingAxes = ResultRank - Rank
        for sourceAxis in 0 ..< Rank {
            let sourceExtent = shape.extent[sourceAxis]
            let resultExtent = resultShape.extent[leadingAxes + sourceAxis]
            precondition(
                sourceExtent == resultExtent || sourceExtent == 1,
                "broadcast source extents must match or be one"
            )
        }

        let sourceShape = shape
        return Pull<ResultRank, Failure, Element>(shape: resultShape) { resultIndex throws(Failure) in
            var sourceIndex = Index<Rank>(repeating: 0)
            for sourceAxis in 0 ..< Rank where sourceShape.extent[sourceAxis] != 1 {
                sourceIndex[sourceAxis] = resultIndex[leadingAxes + sourceAxis]
            }
            return try produce(at: sourceIndex)
        }
    }
}
