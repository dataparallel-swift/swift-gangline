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
/// `Seq` runs each index on the current task in row-major order. It is useful
/// for tests, debugging, and as the semantic reference for concurrent backends.
/// It deliberately ignores task cancellation, runs the complete shape, and
/// retains `Failure == Never`; use a cancellation-aware backend when cooperative
/// cancellation is required. Its `Backend.Context` is `Void`, so omitted
/// contexts have no runtime payload.
public enum Seq: Backend {
    public typealias Failure = Never
    public typealias Context = Void

    /// Runs `body` once for each index in `shape`, in row-major order, without
    /// observing task cancellation.
    @inlinable
    public static func parallelFor<let Rank: Int, BodyFailure: Error>(
        _ shape: Shape<Rank>,
        with _: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, Never>) {
        if Rank == 1 {
            var index = Index<Rank>(repeating: 0)
            for offset in 0 ..< shape.extent[0] {
                index[0] = offset
                do {
                    try body(index)
                } catch {
                    throw .body(error)
                }
            }
            return
        }

        var ix = Index<Rank>(repeating: 0)
        for _ in 0 ..< shape.size {
            do {
                try body(ix)
            } catch {
                throw .body(error)
            }
            var d = Rank - 1
            while d >= 0 {                    // carry-propagating increment (row-major: last axis fastest)
                ix[d] += 1
                if ix[d] < shape.extent[d] {
                    break
                }
                ix[d] = 0
                d -= 1
            }
        }
    }
}
