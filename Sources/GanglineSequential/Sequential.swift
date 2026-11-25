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

/// A serial reference backend.
///
/// `Seq` runs each index synchronously on the calling thread in row-major order. It is useful
/// for tests, debugging, and as the semantic reference for concurrent backends.
/// It does not stop work or report a backend failure due to task cancellation.
/// Bodies run in the calling task, when there is one, and can observe its
/// cancellation state; `Seq` does not shield them. A body-thrown cancellation
/// error is still a body failure. Its `Backend.Context` is `Void`, so omitted
/// contexts have no runtime payload. Prefer `using: .sequential()` at terminals
/// to infer the body error and select the synchronous interface in any scope.
public struct Seq<BodyFailure: Error>: SynchronousBackend {
    public typealias Errors = BodyErrors<BodyFailure>
    public typealias Context = Void

    @inlinable
    public init() {}

    /// Runs `body` once for each index in `shape`, in row-major order, without
    /// checking task cancellation in the backend. Body failures stop the loop.
    @inlinable
    public static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with _: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) throws(BodyFailure) {
        if Rank == 1 {
            var index = Index<Rank>(repeating: 0)
            for offset in 0 ..< shape.extent[0] {
                index[0] = offset
                try body(index)
            }
            return
        }

        // A positive size also lets the compiler eliminate the invariant
        // nonempty-shape check from inlined, checked indexing.
        guard shape.size > 0 else { return }
        var index = Index<Rank>(repeating: 0)
        if Rank == 0 {
            try body(index)
            return
        }

        let inner = Rank - 1
        let width = shape.extent[inner]
        for first in 0 ..< shape.extent[0] {
            index[0] = first
            while true {
                for column in 0 ..< width {
                    index[inner] = column
                    try body(index)
                }

                // Carry only across the axes between the two counted loops.
                var axis = inner - 1
                while axis > 0 {
                    index[axis] += 1
                    if index[axis] < shape.extent[axis] {
                        break
                    }
                    index[axis] = 0
                    axis -= 1
                }
                if axis == 0 {
                    break
                }
            }
        }
    }
}

public extension SynchronousBackend {
    /// Selects serial, synchronous execution with the pipeline's inferred error.
    @inlinable
    static func sequential<E: Error>() -> Seq<E> where Self == Seq<E> {
        Seq()
    }
}
