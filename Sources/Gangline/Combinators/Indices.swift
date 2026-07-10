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

/// Creates a source that produces each zero-origin index in `shape`.
///
/// This is the multidimensional analogue of iota. Producing the source at an
/// index returns that index unchanged.
@inlinable
public func indices<let Rank: Int>(shape: Shape<Rank>) -> Pull<Rank, Never, Index<Rank>> {
    Pull<Rank, Never, Index<Rank>>(shape: shape) { index in index }
}

public extension Pull {
    /// Pairs each produced element with its multidimensional index.
    ///
    /// The index is the first component, matching `Sequence.enumerated()`.
    @inlinable
    func indexed() -> Pull<Rank, Failure, (Index<Rank>, Element)> {
        Pull<Rank, Failure, (Index<Rank>, Element)>(shape: shape) { index throws(Failure) in
            let value = try produce(at: index)
            return (index, value)
        }
    }
}
