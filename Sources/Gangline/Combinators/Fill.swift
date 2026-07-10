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

public extension Pull where Element: Sendable {
    /// Creates a source that produces the same value at every index.
    ///
    /// This overload preserves an explicitly chosen failure type even though
    /// producing the repeated value cannot fail.
    @inlinable
    init(shape: Shape<Rank>, repeating element: Element) {
        self.init(shape: shape) { (_: Index<Rank>) throws(Failure) -> Element in
            element
        }
    }
}

public extension Pull where Failure == Never, Element: Sendable {
    /// Creates a non-throwing source that produces the same value at every index.
    ///
    /// This overload lets the common non-throwing case infer `Failure == Never`.
    @inlinable
    init(shape: Shape<Rank>, repeating element: Element) {
        self.init(shape: shape) { _ in element }
    }
}

/// Creates a non-throwing source that produces `element` at every index in `shape`.
@inlinable
public func fill<let Rank: Int, Element: Sendable>(
    shape: Shape<Rank>,
    repeating element: Element
) -> Pull<Rank, Never, Element> {
    Pull(shape: shape, repeating: element)
}
