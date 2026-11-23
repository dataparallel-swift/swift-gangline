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

/// Lazily groups four sources element by element.
///
/// The sources must have identical shapes and failure types. At each index they
/// are produced once, from left to right. If a source throws, later sources are
/// not produced. The result is a flat tuple, suitable for `map { a, b, c, d in ... }`.
@inlinable @inline(__always) // Keep wide zip inlined so map/drain can eliminate tuples.
public func zip<let Rank: Int, Failure: Error, A, B, C, D>(
    _ a: Pull<Rank, Failure, A>,
    _ b: Pull<Rank, Failure, B>,
    _ c: Pull<Rank, Failure, C>,
    _ d: Pull<Rank, Failure, D>
) -> Pull<Rank, Failure, (A, B, C, D)> {
    precondition(
        a.shape == b.shape && a.shape == c.shape && a.shape == d.shape,
        "zip requires identical shapes"
    )
    return Pull<Rank, Failure, (A, B, C, D)>(shape: a.shape) { index throws(Failure) in
        let aValue = try a.produce(at: index)
        let bValue = try b.produce(at: index)
        let cValue = try c.produce(at: index)
        let dValue = try d.produce(at: index)
        return (aValue, bValue, cValue, dValue)
    }
}

/// Lazily groups five sources element by element.
///
/// The sources must have identical shapes and failure types. At each index they
/// are produced once, from left to right. If a source throws, later sources are
/// not produced. The result is a flat tuple, suitable for `map { a, b, c, d, e in ... }`.
@inlinable @inline(__always)
public func zip<let Rank: Int, Failure: Error, A, B, C, D, E>(
    _ a: Pull<Rank, Failure, A>,
    _ b: Pull<Rank, Failure, B>,
    _ c: Pull<Rank, Failure, C>,
    _ d: Pull<Rank, Failure, D>,
    _ e: Pull<Rank, Failure, E>
) -> Pull<Rank, Failure, (A, B, C, D, E)> {
    precondition(
        a.shape == b.shape && a.shape == c.shape && a.shape == d.shape && a.shape == e.shape,
        "zip requires identical shapes"
    )
    return Pull<Rank, Failure, (A, B, C, D, E)>(shape: a.shape) { index throws(Failure) in
        let aValue = try a.produce(at: index)
        let bValue = try b.produce(at: index)
        let cValue = try c.produce(at: index)
        let dValue = try d.produce(at: index)
        let eValue = try e.produce(at: index)
        return (aValue, bValue, cValue, dValue, eValue)
    }
}

/// Lazily groups six sources element by element.
///
/// The sources must have identical shapes and failure types. At each index they
/// are produced once, from left to right. If a source throws, later sources are
/// not produced. The result is a flat tuple, suitable for `map { a, b, c, d, e, f in ... }`.
@inlinable @inline(__always)
public func zip<let Rank: Int, Failure: Error, A, B, C, D, E, F>(
    _ a: Pull<Rank, Failure, A>,
    _ b: Pull<Rank, Failure, B>,
    _ c: Pull<Rank, Failure, C>,
    _ d: Pull<Rank, Failure, D>,
    _ e: Pull<Rank, Failure, E>,
    _ f: Pull<Rank, Failure, F>
) -> Pull<Rank, Failure, (A, B, C, D, E, F)> {
    precondition(
        a.shape == b.shape && a.shape == c.shape && a.shape == d.shape && a.shape == e.shape && a.shape == f.shape,
        "zip requires identical shapes"
    )
    return Pull<Rank, Failure, (A, B, C, D, E, F)>(shape: a.shape) { index throws(Failure) in
        let aValue = try a.produce(at: index)
        let bValue = try b.produce(at: index)
        let cValue = try c.produce(at: index)
        let dValue = try d.produce(at: index)
        let eValue = try e.produce(at: index)
        let fValue = try f.produce(at: index)
        return (aValue, bValue, cValue, dValue, eValue, fValue)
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

/// Combines four sinks into a sink of flat four-tuples.
///
/// The sinks must have identical shapes and failure types. At each index, the
/// components are sent to their sinks once, from left to right. A failure skips
/// later sinks without undoing earlier consumption.
@inlinable @inline(__always)
public func contrazip<let Rank: Int, Failure: Error, A, B, C, D>(
    _ a: Push<Rank, Failure, A>,
    _ b: Push<Rank, Failure, B>,
    _ c: Push<Rank, Failure, C>,
    _ d: Push<Rank, Failure, D>
) -> Push<Rank, Failure, (A, B, C, D)> {
    precondition(
        a.shape == b.shape && a.shape == c.shape && a.shape == d.shape,
        "contrazip requires identical shapes"
    )
    return Push<Rank, Failure, (A, B, C, D)>(shape: a.shape) { index, tuple throws(Failure) in
        try a.consume(tuple.0, at: index)
        try b.consume(tuple.1, at: index)
        try c.consume(tuple.2, at: index)
        try d.consume(tuple.3, at: index)
    }
}

/// Combines five sinks into a sink of flat five-tuples.
///
/// The sinks must have identical shapes and failure types. At each index, the
/// components are sent to their sinks once, from left to right. A failure skips
/// later sinks without undoing earlier consumption.
@inlinable @inline(__always)
public func contrazip<let Rank: Int, Failure: Error, A, B, C, D, E>(
    _ a: Push<Rank, Failure, A>,
    _ b: Push<Rank, Failure, B>,
    _ c: Push<Rank, Failure, C>,
    _ d: Push<Rank, Failure, D>,
    _ e: Push<Rank, Failure, E>
) -> Push<Rank, Failure, (A, B, C, D, E)> {
    precondition(
        a.shape == b.shape && a.shape == c.shape && a.shape == d.shape && a.shape == e.shape,
        "contrazip requires identical shapes"
    )
    return Push<Rank, Failure, (A, B, C, D, E)>(shape: a.shape) { index, tuple throws(Failure) in
        try a.consume(tuple.0, at: index)
        try b.consume(tuple.1, at: index)
        try c.consume(tuple.2, at: index)
        try d.consume(tuple.3, at: index)
        try e.consume(tuple.4, at: index)
    }
}

/// Combines six sinks into a sink of flat six-tuples.
///
/// The sinks must have identical shapes and failure types. At each index, the
/// components are sent to their sinks once, from left to right. A failure skips
/// later sinks without undoing earlier consumption.
@inlinable @inline(__always)
public func contrazip<let Rank: Int, Failure: Error, A, B, C, D, E, F>(
    _ a: Push<Rank, Failure, A>,
    _ b: Push<Rank, Failure, B>,
    _ c: Push<Rank, Failure, C>,
    _ d: Push<Rank, Failure, D>,
    _ e: Push<Rank, Failure, E>,
    _ f: Push<Rank, Failure, F>
) -> Push<Rank, Failure, (A, B, C, D, E, F)> {
    precondition(
        a.shape == b.shape && a.shape == c.shape && a.shape == d.shape && a.shape == e.shape && a.shape == f.shape,
        "contrazip requires identical shapes"
    )
    return Push<Rank, Failure, (A, B, C, D, E, F)>(shape: a.shape) { index, tuple throws(Failure) in
        try a.consume(tuple.0, at: index)
        try b.consume(tuple.1, at: index)
        try c.consume(tuple.2, at: index)
        try d.consume(tuple.3, at: index)
        try e.consume(tuple.4, at: index)
        try f.consume(tuple.5, at: index)
    }
}
