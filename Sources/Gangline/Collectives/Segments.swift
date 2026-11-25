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

/// Lazy half-open ranges along a logical array axis.
///
/// A descriptor adapts metadata without materialising or validating its contents.
/// Each range must be within the axis used by its consumer. Ranges may be empty,
/// overlap, leave gaps, or appear in any order. They need not partition the axis.
/// See <doc:Reductions> for ordered segmented folds and storage responsibilities.
///
/// Ownership follows the underlying source: collection-backed sources retain
/// their collection value, while borrowed buffers require caller-managed lifetime.
/// Metadata must remain consistent throughout any operation evaluating it, and
/// concurrent evaluation requires compatible access to its storage.
public struct Segments<Failure: Error>: Sendable {
    /// The range of each segment, produced on demand.
    public let ranges: Pull<1, Failure, Range<Int>>

    @inlinable
    init(_ ranges: Pull<1, Failure, Range<Int>>) {
        self.ranges = ranges
    }

    /// Adapts an independently specified range for each segment.
    @inlinable
    @inline(__always)
    public static func ranges(_ source: Pull<1, Failure, Range<Int>>) -> Self {
        Self(source)
    }

    /// Adapts adjacent boundaries: segment `s` is `source[s]..<source[s + 1]`.
    ///
    /// At least one boundary is required; one boundary describes zero segments.
    /// Repeated boundaries describe empty segments. Boundaries must be
    /// nondecreasing and within the consumer's selected axis, but may cover only
    /// part of it. These content requirements are not checked by this adapter.
    /// Swift's range construction and the supplied source may perform checks.
    ///
    /// Each range production reads its lower boundary before its upper boundary.
    /// Adjacent segments may reread their shared boundary. A failure stops that
    /// production without reading further metadata or source elements.
    @inlinable
    @inline(__always)
    public static func offsets(_ source: Pull<1, Failure, Int>) -> Self {
        precondition(source.shape.size > 0, "Segments.offsets requires at least one boundary")
        return Self(Pull(shape: Shape(source.shape.size - 1)) { index throws(Failure) in
            let lower = try source.produce(at: index)
            let upper = try source.produce(at: Index(index[0] + 1))
            return lower ..< upper
        })
    }
}
