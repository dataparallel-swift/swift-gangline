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

private enum ConsumerBackend: Backend {
    typealias Failure = Never

    static func parallelFor<let Rank: Int, BodyFailure: Error>(
        _ shape: Shape<Rank>,
        with _: borrowing Void,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(ExecutionError<BodyFailure, Never>) {
        for linear in 0 ..< shape.size {
            do {
                try body(shape.delinearize(linear))
            } catch {
                throw .body(error)
            }
        }
    }
}

let shape = Shape<1>([3])
let source = Pull(shape: shape) { $0[0] * 2 }

precondition(source.shape == shape)
precondition(source.produce(at: [2]) == 4)

let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
buffer.initialize(repeating: 0)
await source.drain(into: buffer, using: ConsumerBackend.self)
precondition(Array(buffer) == [0, 2, 4])
buffer.deinitialize()
buffer.deallocate()
