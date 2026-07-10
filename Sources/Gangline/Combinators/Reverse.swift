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
    /// Returns a lazy view with the selected axis reversed.
    @inlinable
    func reversed(along axis: Int) -> Pull<Rank, Failure, Element> {
        precondition(axis >= 0 && axis < Rank, "reversed axis must be within the rank")
        let sourceShape = shape
        return Pull<Rank, Failure, Element>(shape: shape) { resultIndex throws(Failure) in
            var sourceIndex = resultIndex
            sourceIndex[axis] = sourceShape.extent[axis] - 1 - resultIndex[axis]
            return try produce(at: sourceIndex)
        }
    }
}

public extension Pull where Rank == 1 {
    /// Returns a lazy view with its only axis reversed.
    @inlinable
    func reversed() -> Pull<1, Failure, Element> {
        reversed(along: 0)
    }
}

public extension Push {
    /// Returns a lazy sink view with the selected axis reversed.
    @inlinable
    func reversed(along axis: Int) -> Push<Rank, Failure, Element> {
        precondition(axis >= 0 && axis < Rank, "reversed axis must be within the rank")
        let destinationShape = shape
        return Push<Rank, Failure, Element>(shape: shape) { sourceIndex, element throws(Failure) in
            var destinationIndex = sourceIndex
            destinationIndex[axis] = destinationShape.extent[axis] - 1 - sourceIndex[axis]
            try consume(element, at: destinationIndex)
        }
    }
}

public extension Push where Rank == 1 {
    /// Returns a lazy sink view with its only axis reversed.
    @inlinable
    func reversed() -> Push<1, Failure, Element> {
        reversed(along: 0)
    }
}
