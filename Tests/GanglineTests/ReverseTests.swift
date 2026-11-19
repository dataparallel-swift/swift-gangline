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

import Gangline
import GanglineSequential
import Testing

@Suite("Reverse")
struct ReverseTests {
    @Test(arguments: [Shape(0, 3), Shape(2, 0)], [0, 1])
    func emptyViewsNeverEvaluateBodies(shape: Shape<2>, axis: Int) {
        let source = Pull(shape: shape) { _ -> Int in
            Issue.record("empty source was evaluated")
            return 0
        }
        let sink = Push(shape: shape) { (_: Index<2>, _: Int) in
            Issue.record("empty sink was evaluated")
        }
        let reversed = source.reversed(along: axis)
        #expect(reversed.shape == shape)
        #expect(Array(reversed, using: .sequential()).isEmpty)
        sink.reversed(along: axis).drain(from: source, using: .sequential())
    }

    @Test func pullReversesOneSelectedAxis() {
        let source = Pull(shape: Shape(2, 3)) {
            $0[0] * 10 + $0[1]
        }
        let result = source.reversed(along: 1)

        #expect(result.shape == source.shape)
        #expect(Array(result, using: .sequential()) == [2, 1, 0, 12, 11, 10])
    }

    @Test func pushReversesOneSelectedAxis() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 6)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let sink = Push(shape: Shape(2, 3), into: buffer).reversed(along: 0)
        sink.drain(from: Pull(from: [1, 2, 3, 4, 5, 6]).reshape(to: sink.shape), using: .sequential())

        #expect(Array(buffer) == [4, 5, 6, 1, 2, 3])
    }

    @Test func rankOneConveniencesReversePullAndPush() {
        let source = Pull(from: [1, 2, 3])
        #expect(Array(source.reversed(), using: .sequential()) == [3, 2, 1])

        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }
        Push(into: buffer).reversed()
            .drain(from: source, using: .sequential())
        #expect(Array(buffer) == [3, 2, 1])
    }

    @Test func axisMustBeWithinTheRank() async {
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape(2, 3)) { _ in 0 }
            _ = source.reversed(along: -1)
        }
        await #expect(processExitsWith: .failure) {
            let sink = Push<2, Never, Int>(shape: Shape(2, 3)) { _, _ in }
            _ = sink.reversed(along: 2)
        }
    }
}
