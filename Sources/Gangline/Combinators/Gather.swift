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

/// Lazily reindexes `source` into a new shape.
///
/// The output and source may have different ranks. For each output index,
/// `index` returns the source index to produce. The mapping may throw the shared
/// pipeline `Failure`.
///
/// The returned source index must be within `source.shape`. This low-level
/// combinator does not add a per-element bounds check.
@inlinable
public func gather<let SourceRank: Int, let OutputRank: Int, Failure: Error, Element>(
    _ source: Pull<SourceRank, Failure, Element>,
    shape: Shape<OutputRank>,
    index: @Sendable @escaping (Index<OutputRank>) throws(Failure) -> Index<SourceRank>
) -> Pull<OutputRank, Failure, Element> {
    Pull<OutputRank, Failure, Element>(shape: shape) { outputIndex throws(Failure) in
        let sourceIndex = try index(outputIndex)
        return try source.produce(at: sourceIndex)
    }
}

/// Lazily reads `source` at the coordinates supplied by `indices`.
///
/// The result has the shape of `indices`, which may have a different rank
/// from `source`. Each evaluation produces one coordinate before reading
/// the source; either producer may throw the shared `Failure`. Coordinates
/// must be within `source.shape` and may repeat. No bounds checks are added.
@inlinable
public func gather<let SourceRank: Int, let OutputRank: Int, Failure: Error, Element>(
    _ source: Pull<SourceRank, Failure, Element>,
    at indices: Pull<OutputRank, Failure, Index<SourceRank>>
) -> Pull<OutputRank, Failure, Element> {
    gather(source, shape: indices.shape) { index throws(Failure) in
        try indices.produce(at: index)
    }
}
