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
/// Returned destination indexes must be within `destination.shape`. Repeated
/// destinations must be supported by the destination and selected backend;
/// concurrent collisions require a destination safe for concurrent repeated
/// writes. This combinator supplies neither accumulation, per-element bounds
/// checks nor synchronisation for collisions.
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

/// Lazily routes incoming elements to the coordinates supplied by `indices`.
///
/// The returned sink has the shape of `indices`, which may have a different
/// rank from `destination`. Each consumption produces one coordinate before
/// calling the destination. Both share the same `Failure` type.
///
/// Coordinates must be within `destination.shape`. As with
/// ``scatter(into:shape:index:)``, the destination and backend must support
/// any repeated writes. Routing adds no bounds checks or synchronisation.
@inlinable
public func scatter<let SourceRank: Int, let DestinationRank: Int, Failure: Error, Element>(
    into destination: Push<DestinationRank, Failure, Element>,
    at indices: Pull<SourceRank, Failure, Index<DestinationRank>>
) -> Push<SourceRank, Failure, Element> {
    scatter(into: destination, shape: indices.shape) { index throws(Failure) in
        try indices.produce(at: index)
    }
}

/// Lazily routes incoming destination-index and payload pairs into `destination`.
///
/// `shape` describes the contribution domain, which may have a different rank
/// from the destination. Each pair's payload is consumed at its supplied
/// destination index; the contribution's source coordinate is ignored.
/// Destination failures propagate as the shared pipeline `Failure`.
///
/// Supplied destination indexes must be within `destination.shape`. Repeated
/// destinations must be supported by the destination and selected backend;
/// concurrent collisions require a destination safe for concurrent repeated
/// writes. For example, a read-modify-write accumulating destination can handle
/// repeated indexes with sequential execution, but needs synchronisation for
/// concurrent execution. Neither scatter overload supplies accumulation or
/// atomicity, allocates output storage, or reads an existing destination value.
/// Routing adds no per-element bounds checks or collision synchronisation.
/// This overload does not accept optional destinations; use
/// ``scatter(into:shape:index:)`` for optional index-directed routing.
@inlinable
public func scatter<let SourceRank: Int, let DestinationRank: Int, Failure: Error, Element>(
    into destination: Push<DestinationRank, Failure, Element>,
    shape: Shape<SourceRank>
) -> Push<SourceRank, Failure, (Index<DestinationRank>, Element)> {
    Push<SourceRank, Failure, (Index<DestinationRank>, Element)>(shape: shape) { _, pair throws(Failure) in
        try destination.consume(pair.1, at: pair.0)
    }
}
