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
    /// Wraps a row-major random-access collection as a source with an explicit shape.
    ///
    /// ```swift
    /// let matrix = Pull<2, Never, Int>(shape: Shape([2, 3]), from: [1, 2, 3, 4, 5, 6])
    /// ```
    ///
    /// The collection count must exactly match `shape.size`. This overload
    /// preserves an explicitly chosen failure type even though collection access
    /// cannot introduce that failure.
    @inlinable
    init<Source: RandomAccessCollection & Sendable>(shape: Shape<Rank>, from source: Source)
        where Source.Element == Element
    {
        precondition(
            source.count == shape.size,
            "Pull.init(shape:from:) requires collection count (\(source.count)) " +
                "to equal shape element count (\(shape.size))"
        )
        self.init(shape: shape) { (index: Index<Rank>) throws(Failure) -> Element in
            source[source.index(source.startIndex, offsetBy: shape.linearize(index))]
        }
    }
}

public extension Pull where Failure == Never {
    /// Wraps a row-major random-access collection as a non-throwing source.
    ///
    /// The collection count must exactly match `shape.size`. This overload lets
    /// the common non-throwing case infer `Failure == Never`.
    @inlinable
    init<Source: RandomAccessCollection & Sendable>(shape: Shape<Rank>, from source: Source)
        where Source.Element == Element
    {
        precondition(
            source.count == shape.size,
            "Pull.init(shape:from:) requires collection count (\(source.count)) " +
                "to equal shape element count (\(shape.size))"
        )
        self.init(shape: shape) { index in
            source[source.index(source.startIndex, offsetBy: shape.linearize(index))]
        }
    }
}

public extension Pull where Rank == 1 {
    /// Wraps a one-dimensional random-access collection as a source.
    ///
    /// This overload preserves an explicitly chosen failure type:
    ///
    /// ```swift
    /// let xs: Pull<1, MyError, Int> = Pull(from: [1, 2, 3])
    /// ```
    @inlinable
    init<Source: RandomAccessCollection & Sendable>(from source: Source)
        where Source.Element == Element
    {
        self.init(shape: Shape([source.count]), from: source)
    }
}

public extension Pull where Rank == 1, Failure == Never {
    /// Wraps a one-dimensional random-access collection as a non-throwing source.
    ///
    /// This overload is intentionally separate from the typed-failure overload so
    /// simple code can infer `Failure == Never`:
    ///
    /// ```swift
    /// let xs = Pull(from: [1, 2, 3])
    /// ```
    @inlinable
    init<Source: RandomAccessCollection & Sendable>(from source: Source)
        where Source.Element == Element
    {
        self.init(shape: Shape([source.count]), from: source)
    }
}
