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

public extension Push {
    /// Creates a sink that discards every consumed element.
    ///
    /// This overload preserves an explicitly chosen failure type even though
    /// consuming an element cannot fail.
    @inlinable
    init(shape: Shape<Rank>, discarding _: Element.Type) {
        self.init(shape: shape) { _, _ throws(Failure) in }
    }
}

public extension Push where Failure == Never {
    /// Creates a non-throwing sink that discards every consumed element.
    @inlinable
    init(shape: Shape<Rank>, discarding _: Element.Type) {
        self.init(shape: shape) { _, _ in }
    }
}

/// Creates a non-throwing sink that discards every consumed element.
///
/// This is a semantic no-op sink. It is not an optimization barrier and should
/// not be used as a reliable black-hole sink for benchmarks.
@inlinable
public func discard<let Rank: Int, Element>(
    shape: Shape<Rank>,
    as _: Element.Type = Element.self
) -> Push<Rank, Never, Element> {
    Push(shape: shape, discarding: Element.self)
}
