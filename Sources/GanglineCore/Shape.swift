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

/// The extents of a fixed-rank, row-major multidimensional array.
///
/// A shape stores one extent per dimension. The first extent is the outermost
/// dimension and the last extent is the innermost, fast-varying dimension.
///
/// ```swift
/// let matrix = Shape(2, 3)
/// matrix.rank                     // 2
/// matrix.size                     // 6
///
/// matrix.linearize(Index(0, 0))   // 0
/// matrix.linearize(Index(0, 1))   // 1
/// matrix.linearize(Index(0, 2))   // 2
/// matrix.linearize(Index(1, 0))   // 3
/// matrix.linearize(Index(1, 2))   // 5
/// matrix.delinearize(5)           // Index<2>([1, 2])
/// ```
///
/// `Shape()` represents a scalar shape. Its size is the empty product,
/// which is `1`, and its only coordinate is `Index()`.
///
/// Extents must be non-negative. Zero extents are allowed and produce an empty
/// shape with `size == 0`, for example `Shape(3, 0, 1)`.
///
/// Passing an invalid extent, coordinate, or linear offset to an operation with
/// a documented valid range is a programmer error and may trap. Use
/// ``contains(_:)`` to validate coordinates derived from external data before
/// passing them to preconditioned operations.
public struct Shape<let Rank: Int>: Sendable {
    /// The extent of each dimension, ordered outermost to innermost.
    public let extent: Index<Rank>

    /// Total number of elements in an array of this shape.
    public let size: Int

    /// Creates a shape from per-dimension extents.
    ///
    /// ```swift
    /// let image = Shape<3>([1080, 1920, 4])   // height, width, channel
    /// ```
    ///
    /// Every extent must be non-negative. The total size must fit in `Int`.
    /// Empty shapes are valid: if any extent is zero, `size` is zero.
    @inlinable
    public init(_ extent: InlineArray<Rank, Int>) {
        self.init(Index(extent))
    }

    /// Creates a shape from an index holding its per-dimension extents.
    ///
    /// Every extent must be non-negative and the total size must fit in `Int`.
    @inlinable
    public init(_ extent: Index<Rank>) {
        var hasZeroExtent = false
        for d in 0 ..< Rank {
            precondition(
                extent[d] >= 0,
                "shape extent at dimension \(d) must be non-negative; got \(extent[d])"
            )
            if extent[d] == 0 {
                hasZeroExtent = true
            }
        }

        if hasZeroExtent {
            self.size = 0
        } else {
            var size = 1
            for d in 0 ..< Rank {
                let next = size.multipliedReportingOverflow(by: extent[d])
                precondition(
                    !next.overflow,
                    "shape size must fit in Int; multiplying partial size \(size) "
                        + "by extent \(extent[d]) at dimension \(d) overflowed"
                )
                size = next.partialValue
            }
            self.size = size
        }

        self.extent = extent
    }

    /// The number of dimensions in this shape.
    @inlinable
    public var rank: Int {
        Rank
    }

    /// Returns whether an index identifies an element in this shape.
    ///
    /// Every component of a contained index is non-negative and less than the
    /// corresponding extent. A zero-sized shape contains no indices. A
    /// rank-zero scalar shape contains its sole index, `Index()`.
    @inlinable
    public func contains(_ index: Index<Rank>) -> Bool {
        for d in 0 ..< Rank {
            if index[d] < 0 || index[d] >= extent[d] {
                return false
            }
        }
        return true
    }

    /// Returns the row-major linear offset of a multidimensional index.
    ///
    /// The last dimension is fast-varying. For `Shape(2, 3, 4)`, moving
    /// from `[0, 0, 0]` to `[0, 0, 1]` increases the linear offset by `1`, while
    /// moving from `[0, 0, 0]` to `[1, 0, 0]` increases it by `12`.
    ///
    /// Each index component must satisfy `0 <= index[d] < extent[d]`. A
    /// zero-sized shape has no valid index.
    @inlinable
    public func linearize(_ index: Index<Rank>) -> Int {
        precondition(
            size > 0,
            "cannot linearize an index because the shape contains a zero extent"
        )

        var lin = 0
        for d in 0 ..< Rank {
            precondition(
                index[d] >= 0 && index[d] < extent[d],
                "shape index component \(index[d]) is out of bounds at dimension \(d); "
                    + "expected 0..<\(extent[d])"
            )
            lin = lin &* extent[d] &+ index[d]
        }
        return lin
    }

    /// Returns the multidimensional index for a row-major linear offset.
    ///
    /// This is the inverse of ``linearize(_:)`` for valid coordinates and
    /// offsets.
    ///
    /// The linear offset must satisfy `0 <= linear < size`. A zero-sized shape
    /// has no valid linear offset.
    @inlinable
    public func delinearize(_ linear: Int) -> Index<Rank> {
        precondition(
            linear >= 0 && linear < size,
            "linear index \(linear) is out of bounds for shape; expected 0..<\(size)"
        )

        var remainder = linear
        var index = Index<Rank>(repeating: 0)
        guard Rank > 0 else { return index }
        for d in (1 ..< Rank).reversed() {
            index[d] = remainder % extent[d]
            remainder /= extent[d]
        }
        // A valid linear offset leaves a remainder smaller than extent[0].
        index[0] = remainder
        return index
    }

    /// Returns the intersection of two zero-origin rectangular index domains.
    ///
    /// Each result extent is the minimum of the corresponding input extents.
    @inlinable
    public func intersection(_ other: Shape<Rank>) -> Shape<Rank> {
        Shape(Index<Rank> { d in
            min(self.extent[d], other.extent[d])
        })
    }
}

extension Shape: Equatable {
    /// Returns whether two shapes have identical extents.
    @inlinable
    public static func == (lhs: Shape<Rank>, rhs: Shape<Rank>) -> Bool {
        for d in 0 ..< Rank {
            if lhs.extent[d] != rhs.extent[d] {
                return false
            }
        }
        return true
    }
}

extension Shape: Hashable {
    /// Hashes this shape's extents in dimension order.
    @inlinable
    public func hash(into hasher: inout Hasher) {
        for d in 0 ..< Rank {
            hasher.combine(extent[d])
        }
    }
}

extension Shape: CustomStringConvertible {
    /// A source-like representation of this shape.
    public var description: String {
        var result = "Shape<\(Rank)>(["
        for d in 0 ..< Rank {
            if d > 0 {
                result += ", "
            }
            result += String(extent[d])
        }
        result += "])"
        return result
    }
}

public extension Shape where Rank == 0 {
    /// Creates a scalar shape containing one element.
    @inlinable
    init() {
        self.init(Index())
    }
}

public extension Shape where Rank == 1 {
    /// Creates a one-dimensional shape with a non-negative extent.
    @inlinable
    init(_ extent: Int) {
        self.init(Index(extent))
    }
}

public extension Shape where Rank == 2 {
    /// Creates a shape from its outer and inner extents.
    ///
    /// Extents must be non-negative and the total size must fit in `Int`.
    @inlinable
    init(_ first: Int, _ second: Int) {
        self.init(Index(first, second))
    }
}

public extension Shape where Rank == 3 {
    /// Creates a shape from extents in outermost-to-innermost axis order.
    ///
    /// Extents must be non-negative and the total size must fit in `Int`.
    @inlinable
    init(_ first: Int, _ second: Int, _ third: Int) {
        self.init(Index(first, second, third))
    }
}
