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

/// Lazily pairs two sources element by element.
///
/// The sources must have identical shapes and failure types. At each index,
/// `a` is produced before `b`. If `a` throws, `b` is not produced.
@inlinable
public func zip<let Rank: Int, Failure: Error, A, B>(
    _ a: Pull<Rank, Failure, A>,
    _ b: Pull<Rank, Failure, B>
) -> Pull<Rank, Failure, (A, B)> {
    precondition(a.shape == b.shape, "zip requires identical shapes")
    return Pull<Rank, Failure, (A, B)>(shape: a.shape) { index throws(Failure) in
        let aValue = try a.produce(at: index)
        let bValue = try b.produce(at: index)
        return (aValue, bValue)
    }
}

/// Lazily groups three sources element by element.
///
/// The sources must have identical shapes and failure types. At each index they
/// are produced from left to right. If a source throws, later sources are not
/// produced.
@inlinable
public func zip<let Rank: Int, Failure: Error, A, B, C>(
    _ a: Pull<Rank, Failure, A>,
    _ b: Pull<Rank, Failure, B>,
    _ c: Pull<Rank, Failure, C>
) -> Pull<Rank, Failure, (A, B, C)> {
    precondition(
        a.shape == b.shape && b.shape == c.shape,
        "zip requires identical shapes"
    )
    return Pull<Rank, Failure, (A, B, C)>(shape: a.shape) { index throws(Failure) in
        let aValue = try a.produce(at: index)
        let bValue = try b.produce(at: index)
        let cValue = try c.produce(at: index)
        return (aValue, bValue, cValue)
    }
}

/// Combines two sinks into a sink of pairs.
///
/// The sinks must have identical shapes and failure types. At each index, the
/// first component is sent to `a` before the second component is sent to `b`.
/// If `a` throws, `b` is not invoked for that value.
@inlinable
public func contrazip<let Rank: Int, Failure: Error, A, B>(
    _ a: Push<Rank, Failure, A>,
    _ b: Push<Rank, Failure, B>
) -> Push<Rank, Failure, (A, B)> {
    precondition(a.shape == b.shape, "contrazip requires identical shapes")
    return Push<Rank, Failure, (A, B)>(shape: a.shape) { index, pair throws(Failure) in
        try a.consume(pair.0, at: index)
        try b.consume(pair.1, at: index)
    }
}

/// Combines three sinks into a sink of triples.
///
/// The sinks must have identical shapes and failure types. At each index, the
/// components are sent to their sinks from left to right. If a sink throws,
/// later sinks are not invoked for that value.
@inlinable
public func contrazip<let Rank: Int, Failure: Error, A, B, C>(
    _ a: Push<Rank, Failure, A>,
    _ b: Push<Rank, Failure, B>,
    _ c: Push<Rank, Failure, C>
) -> Push<Rank, Failure, (A, B, C)> {
    precondition(
        a.shape == b.shape && b.shape == c.shape,
        "contrazip requires identical shapes"
    )
    return Push<Rank, Failure, (A, B, C)>(shape: a.shape) { index, triple throws(Failure) in
        try a.consume(triple.0, at: index)
        try b.consume(triple.1, at: index)
        try c.consume(triple.2, at: index)
    }
}
