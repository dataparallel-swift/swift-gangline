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

/// Lazily routes a source shape into `destination`.
///
/// The source and destination may have different ranks. For each source index,
/// `index` returns the destination index to consume, or `nil` to drop the
/// element. The mapping may throw the shared pipeline `Failure`.
///
/// Returned destination indexes must be within `destination.shape`. They must
/// also be unique unless `destination` supports concurrent repeated writes.
/// This low-level combinator adds neither per-element bounds checks nor
/// synchronization for collisions.
@inlinable
public func scatter<let SourceRank: Int, let DestinationRank: Int, Failure: Error, Element>(
    into destination: Push<DestinationRank, Failure, Element>,
    shape: Shape<SourceRank>,
    index: @Sendable @escaping (Index<SourceRank>) throws(Failure) -> Index<DestinationRank>?
) -> Push<SourceRank, Failure, Element> {
    Push<SourceRank, Failure, Element>(shape: shape) { sourceIndex, element throws(Failure) in
        guard let destinationIndex = try index(sourceIndex) else { return }
        try destination.consume(element, at: destinationIndex)
    }
}
