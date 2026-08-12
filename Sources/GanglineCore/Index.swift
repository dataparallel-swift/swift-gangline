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
/// let index: Index<2> = [1, 2]        // row 1, column 2
/// let shape = Shape<2>([3, 4])        // 3 rows, 4 columns
/// shape.linearize(index)              // 6
/// ```
///
/// `Shape` uses row-major order. That means the last component is the
/// fast-varying component: for `Shape<2>([2, 3])`, row-major traversal visits
/// `[0, 0]`, `[0, 1]`, `[0, 2]`, `[1, 0]`, `[1, 1]`, `[1, 2]`.
///
/// Rank zero is valid. `Index<0>` is `[]`, the single coordinate of a scalar
/// `Shape<0>`.
///
/// Supported optimized toolchains scalarize representative low-rank indexes to
/// regular `Int` values, including across an opaque function boundary. This is
/// compiler behavior rather than a semantic guarantee; the repository's
/// optimized-IR checks protect the cases on which Gangline currently relies.
public typealias Index<let Rank: Int> = InlineArray<Rank, Int>
