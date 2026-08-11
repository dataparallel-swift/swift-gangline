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
import GanglineTestKit
import Testing

private typealias RawTerminalBackend = ReferenceSequentialBackend<Never>

private enum RawTerminalFailure: Error {
    case unused
}

@Suite("Raw terminals")
struct RawTerminalTests {
    @Test func shapedPullReadsBorrowedBufferInRowMajorOrder() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: 0)
        buffer[0] = 10
        buffer[1] = 11
        buffer[2] = 20
        buffer[3] = 21
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let source = Pull(shape: Shape<2>([2, 2]), from: UnsafeBufferPointer(buffer))

        #expect(source.shape == Shape<2>([2, 2]))
        #expect(source.produce(at: [0, 0]) == 10)
        #expect(source.produce(at: [0, 1]) == 11)
        #expect(source.produce(at: [1, 0]) == 20)
        #expect(source.produce(at: [1, 1]) == 21)

        buffer[1] = 12
        #expect(source.produce(at: [0, 1]) == 12)
    }

    @Test func rankOnePullBufferInitializersInferAndPreserveFailure() throws {
        let mutableBuffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        mutableBuffer.initialize(repeating: 7)
        defer {
            mutableBuffer.deinitialize()
            mutableBuffer.deallocate()
        }
        let buffer = UnsafeBufferPointer(mutableBuffer)

        func acceptsNever(_ source: Pull<1, Never, Int>) -> Int {
            source.shape.size
        }

        let inferred = Pull(from: buffer)
        let typed: Pull<1, RawTerminalFailure, Int> = Pull(from: buffer)

        #expect(acceptsNever(inferred) == 3)
        #expect(inferred.produce(at: [2]) == 7)
        #expect(try typed.produce(at: [2]) == 7)
    }

    @Test func pullDrainIntoAssignsInitializedBuffer() async {
        let pull = Pull(shape: Shape<2>([2, 2])) { ix in
            ix[0] * 10 + ix[1]
        }

        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: -1)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        await pull.drain(into: buffer, using: RawTerminalBackend.self)
        #expect(Array(buffer) == [0, 1, 10, 11])
    }

    @Test func pullDrainInitializingInitializesUninitializedBuffer() async {
        let pull = Pull(shape: Shape([3])) { $0[0] + 3 }
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        var initialized = false
        defer {
            if initialized {
                buffer.deinitialize()
            }
            buffer.deallocate()
        }

        await pull.drain(initializing: buffer, using: RawTerminalBackend.self)
        initialized = true
        #expect(Array(buffer) == [3, 4, 5])
    }

    @Test func pushDrainFromAssignsInitializedBuffer() async {
        let pull = Pull(shape: Shape<2>([2, 2])) { ix in
            ix[0] * 10 + ix[1]
        }

        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        buffer.initialize(repeating: -1)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let sink = Push(shape: Shape<2>([2, 2]), into: buffer)
        await sink.drain(from: pull, using: RawTerminalBackend.self)
        #expect(Array(buffer) == [0, 1, 10, 11])
    }

    @Test func pushInitializingSinkInitializesUninitializedBuffer() async {
        let pull = Pull(shape: Shape<2>([2, 2])) { ix in
            ix[0] * 10 + ix[1]
        }

        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        var initialized = false
        defer {
            if initialized {
                buffer.deinitialize()
            }
            buffer.deallocate()
        }

        let sink = Push(shape: Shape<2>([2, 2]), initializing: buffer)
        await sink.drain(from: pull, using: RawTerminalBackend.self)
        initialized = true
        #expect(Array(buffer) == [0, 1, 10, 11])
    }

    @Test func pullDrainsRequireMatchingBufferCounts() async {
        await #expect(processExitsWith: .failure) {
            let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
            buffer.initialize(repeating: 0)
            defer {
                buffer.deinitialize()
                buffer.deallocate()
            }

            let pull = Pull(shape: Shape([3])) { $0[0] }
            await pull.drain(into: buffer, using: RawTerminalBackend.self)
        }

        await #expect(processExitsWith: .failure) {
            let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
            defer {
                buffer.deallocate()
            }

            let pull = Pull(shape: Shape([3])) { $0[0] }
            await pull.drain(initializing: buffer, using: RawTerminalBackend.self)
        }
    }

    @Test func pushDrainRequiresMatchingSourceAndSinkShapes() async {
        await #expect(processExitsWith: .failure) {
            let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
            buffer.initialize(repeating: 0)
            defer {
                buffer.deinitialize()
                buffer.deallocate()
            }

            let pull = Pull(shape: Shape([3])) { $0[0] }
            let sink = Push(shape: Shape([2]), into: buffer)
            await sink.drain(from: pull, using: RawTerminalBackend.self)
        }
    }

    @Test func explicitlyTypedPushBufferInitializersRequireMatchingCounts() async {
        await #expect(processExitsWith: .failure) {
            let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
            buffer.initialize(repeating: 0)
            defer {
                buffer.deinitialize()
                buffer.deallocate()
            }

            let _: Push<1, RawTerminalFailure, Int> = Push(shape: Shape([3]), into: buffer)
        }

        await #expect(processExitsWith: .failure) {
            let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
            defer {
                buffer.deallocate()
            }

            let _: Push<1, RawTerminalFailure, Int> = Push(shape: Shape([3]), initializing: buffer)
        }
    }

    @Test func inferredPushBufferInitializersRequireMatchingCounts() async {
        await #expect(processExitsWith: .failure) {
            let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
            buffer.initialize(repeating: 0)
            defer {
                buffer.deinitialize()
                buffer.deallocate()
            }

            _ = Push(shape: Shape([3]), into: buffer)
        }

        await #expect(processExitsWith: .failure) {
            let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
            defer {
                buffer.deallocate()
            }

            _ = Push(shape: Shape([3]), initializing: buffer)
        }
    }

    @Test func pullBufferInitializersRequireMatchingCounts() async {
        await #expect(processExitsWith: .failure) {
            let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
            buffer.initialize(repeating: 0)
            defer {
                buffer.deinitialize()
                buffer.deallocate()
            }

            let _: Pull<1, RawTerminalFailure, Int> = Pull(
                shape: Shape([3]),
                from: UnsafeBufferPointer(buffer)
            )
        }

        await #expect(processExitsWith: .failure) {
            let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
            buffer.initialize(repeating: 0)
            defer {
                buffer.deinitialize()
                buffer.deallocate()
            }

            _ = Pull(shape: Shape([3]), from: UnsafeBufferPointer(buffer))
        }
    }
}
