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
    /// Routes each indexed value to this sink and `other`.
    ///
    /// The sinks must have identical shapes and failure types. This sink consumes
    /// each value first. If it throws, `other` is not invoked for that value.
    @inlinable
    func alongside(_ other: Push<Rank, Failure, Element>) -> Push<Rank, Failure, Element> {
        precondition(shape == other.shape, "alongside requires identical shapes")
        return Push<Rank, Failure, Element>(shape: shape) { index, element throws(Failure) in
            try self.consume(element, at: index)
            try other.consume(element, at: index)
        }
    }
}

/// Precedence for chaining sink fan-out branches.
precedencegroup FanoutPrecedence {
    associativity: left
    higherThan: AssignmentPrecedence
}

/// Arrow fan-out: routes each indexed value to two sinks.
infix operator &&&: FanoutPrecedence

/// Routes each indexed value to `first` and `second`.
///
/// The sinks must have identical shapes and failure types. `first` consumes each
/// value before `second`.
@inlinable
public func &&& <let Rank: Int, Failure: Error, Element>(
    _ first: Push<Rank, Failure, Element>,
    _ second: Push<Rank, Failure, Element>
) -> Push<Rank, Failure, Element> {
    first.alongside(second)
}
