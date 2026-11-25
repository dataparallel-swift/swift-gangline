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

/// A fixed-rank tuple of `Int` values used as either a coordinate or an extent.
///
/// The rank is part of the type, so a two-dimensional index and a
/// three-dimensional index are different types. Dimensions are ordered from the
/// outermost axis to the innermost axis.
///
/// ```swift
/// let index = Index(1, 2)             // row 1, column 2
/// let shape = Shape(3, 4)        // 3 rows, 4 columns
/// shape.linearize(index)              // 6
/// ```
///
/// `Shape` uses row-major order. That means the last component is the
/// fast-varying component: for `Shape(2, 3)`, row-major traversal visits
/// `[0, 0]`, `[0, 1]`, `[0, 2]`, `[1, 0]`, `[1, 1]`, `[1, 2]`.
///
/// Rank zero is valid. `Index()` is the single coordinate of a scalar
/// `Shape<0>`.
///
/// Supported optimised toolchains scalarise representative low-rank indexes to
/// regular `Int` values, including across an opaque function boundary. This is
/// compiler behaviour rather than a semantic guarantee; the repository's
/// optimised-IR checks protect the cases on which Gangline currently relies.
///
/// `Index([1, 2])` uses an inline-array literal, whose length is checked at
/// compile time and can infer the rank. Bare array literals are intentionally
/// unsupported: ordinary literal conformance loses static length checking and
/// rank inference, and Swift 6.2 can retain temporary array setup even under
/// optimisation. Reconsider it separately when the compiler support floor changes.
@frozen
public struct Index<let Rank: Int>: Sendable, BitwiseCopyable {
    /// Frozen inline storage lets external clients scalarise fixed-rank indices.
    @usableFromInline
    var _components: InlineArray<Rank, Int>

    /// Creates an index from inline components, preserving static rank inference.
    @inlinable
    public init(_ components: InlineArray<Rank, Int>) {
        _components = components
    }

    /// Creates an index with the same value in every component.
    @inlinable
    public init(repeating value: Int) {
        _components = InlineArray(repeating: value)
    }

    /// Creates components in axis order using `next`.
    @inlinable
    public init<E: Error>(_ next: (Int) throws(E) -> Int) throws(E) {
        _components = try InlineArray(next)
    }

    /// The number of components in this index.
    @inlinable
    public var count: Int {
        Rank
    }

    /// Reads or updates the component at an axis in `0..<Rank`.
    @inlinable
    public subscript(axis: Int) -> Int {
        // Forward component access; get/set wrappers inhibit fusion on Swift 6.4.
        _read { yield _components[axis] }
        _modify { yield &_components[axis] }
    }
}

extension Index: Equatable {
    /// Returns whether every component is equal.
    @inlinable
    public static func == (lhs: Self, rhs: Self) -> Bool {
        for axis in 0 ..< Rank {
            if lhs[axis] != rhs[axis] {
                return false
            }
        }
        return true
    }
}

extension Index: Hashable {
    /// Hashes components in axis order.
    @inlinable
    public func hash(into hasher: inout Hasher) {
        for axis in 0 ..< Rank {
            hasher.combine(self[axis])
        }
    }
}

extension Index: CustomStringConvertible {
    /// A source-like representation of this index.
    public var description: String {
        var result = "Index<\(Rank)>(["
        for axis in 0 ..< Rank {
            if axis > 0 {
                result += ", "
            }
            result += String(self[axis])
        }
        return result + "])"
    }
}

public extension Index where Rank == 0 {
    /// Creates the sole coordinate of a scalar domain.
    @inlinable
    init() {
        self.init([])
    }
}

public extension Index where Rank == 1 {
    /// Creates a one-dimensional index.
    @inlinable
    init(_ component: Int) {
        self.init([component])
    }
}

public extension Index where Rank == 2 {
    /// Creates a two-dimensional index from its outer and inner components.
    @inlinable
    init(_ first: Int, _ second: Int) {
        self.init([first, second])
    }
}

public extension Index where Rank == 3 {
    /// Creates a three-dimensional index in outermost-to-innermost axis order.
    @inlinable
    init(_ first: Int, _ second: Int, _ third: Int) {
        self.init([first, second, third])
    }
}
