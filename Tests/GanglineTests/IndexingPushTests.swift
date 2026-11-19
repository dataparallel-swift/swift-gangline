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

@Suite("Indexing Push combinators")
struct IndexingPushTests {
    @Test func shiftedRoutesIntoRectangularRegion() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 12)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let destination = Push(shape: Shape(3, 4), into: buffer)
        let region = destination.shifted(by: Index([1, 1]), shape: Shape(2, 2))
        let source = Pull(shape: region.shape) { $0[0] * 10 + $0[1] + 1 }
        region.drain(from: source, using: .sequential())

        #expect(Array(buffer) == [0, 0, 0, 0, 0, 1, 2, 0, 0, 11, 12, 0])
    }

    @Test func rankOneShiftedUsesOffsetAndCount() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 5)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let sink = Push(into: buffer).shifted(by: 2, count: 3)
        sink.drain(from: Pull(from: [7, 8, 9]), using: .sequential())

        #expect(Array(buffer) == [0, 0, 7, 8, 9])
    }

    @Test(arguments: [0, 1, 3])
    func splitCreatesDisjointAxisViews(position: Int) {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 6)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let destination = Push(shape: Shape(2, 3), into: buffer)
        let parts = destination.split(along: 1, at: position)
        let lowerSource = Pull(shape: parts.lower.shape) { $0[0] * 10 + $0[1] }
        let upperSource = Pull(shape: parts.upper.shape) { $0[0] * 10 + $0[1] + position }
        parts.lower.drain(from: lowerSource, using: .sequential())
        parts.upper.drain(from: upperSource, using: .sequential())

        #expect(parts.lower.shape == Shape(2, position))
        #expect(parts.upper.shape == Shape(2, 3 - position))
        #expect(Array(buffer) == [0, 1, 2, 10, 11, 12])
    }

    @Test func rankOneSplitUsesAxisZero() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 5)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let (left, right) = Push(into: buffer).split(at: 2)
        left.drain(from: Pull(from: [1, 2]), using: .sequential())
        right.drain(from: Pull(from: [3, 4, 5]), using: .sequential())

        #expect(Array(buffer) == [1, 2, 3, 4, 5])
    }

    @Test func pushConcatRoutesAlongSelectedAxis() {
        let leading = UnsafeMutableBufferPointer<Int>.allocate(capacity: 2)
        let trailing = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
        leading.initialize(repeating: 0)
        trailing.initialize(repeating: 0)
        defer {
            leading.deinitialize()
            leading.deallocate()
            trailing.deinitialize()
            trailing.deallocate()
        }

        let a = Push(shape: Shape(2, 1), into: leading)
        let b = Push(shape: Shape(2, 2), into: trailing)
        let sink = concat(a, b, along: 1)
        let source = Pull(shape: sink.shape) { $0[0] * 10 + $0[1] }
        sink.drain(from: source, using: .sequential())

        #expect(Array(leading) == [0, 10])
        #expect(Array(trailing) == [1, 2, 11, 12])
    }

    @Test(arguments: [(2, 3), (0, 3), (2, 0), (0, 0)])
    func rankOnePushConcatUsesAxisZero(firstCount: Int, secondCount: Int) {
        let first = UnsafeMutableBufferPointer<Int>.allocate(capacity: firstCount)
        let second = UnsafeMutableBufferPointer<Int>.allocate(capacity: secondCount)
        first.initialize(repeating: 0)
        second.initialize(repeating: 0)
        defer {
            first.deinitialize()
            first.deallocate()
            second.deinitialize()
            second.deallocate()
        }

        let sink = concat(Push(into: first), Push(into: second))
        sink.drain(from: Pull(shape: sink.shape) { $0[0] + 1 }, using: .sequential())

        #expect(Array(first) == Array(0 ..< firstCount).map { $0 + 1 })
        #expect(Array(second) == Array(firstCount ..< firstCount + secondCount).map { $0 + 1 })
    }

    @Test func shiftedAndSplitValidateTheirRegions() async {
        await #expect(processExitsWith: .failure) {
            let sink = Push<2, Never, Int>(shape: Shape(2, 3)) { _, _ in }
            _ = sink.shifted(by: Index([-1, 0]), shape: Shape(1, 1))
        }
        await #expect(processExitsWith: .failure) {
            let sink = Push<2, Never, Int>(shape: Shape(2, 3)) { _, _ in }
            _ = sink.shifted(by: Index([1, 2]), shape: Shape(2, 2))
        }
        await #expect(processExitsWith: .failure) {
            let sink = Push<2, Never, Int>(shape: Shape(2, 3)) { _, _ in }
            _ = sink.split(along: 2, at: 1)
        }
        await #expect(processExitsWith: .failure) {
            let sink = Push<2, Never, Int>(shape: Shape(2, 3)) { _, _ in }
            _ = sink.split(along: 1, at: 4)
        }
    }
}
