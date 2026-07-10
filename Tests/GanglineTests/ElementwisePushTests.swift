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
import Synchronization
import Testing

@Suite("Element-wise Push combinators")
struct ElementwisePushTests {
    @Test func contramapTransformsBeforeConsumption() async {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let sink: Push<1, Never, Double> = Push(into: buffer).contramap {
            Int($0.rounded())
        }
        await sink.drain(from: Pull(from: [1.4, 2.6, 3.5]), using: Seq.self)

        #expect(Array(buffer) == [1, 3, 4])
    }

    @Test func indexDependentContramapSupportsOneAndTwoAuxiliarySources() async {
        let singleBuffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        let multiBuffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        singleBuffer.initialize(repeating: 0)
        multiBuffer.initialize(repeating: 0)
        defer {
            singleBuffer.deinitialize()
            singleBuffer.deallocate()
            multiBuffer.deinitialize()
            multiBuffer.deallocate()
        }

        let weights = Pull(from: [10, 20, 30])
        let offsets = Pull(from: [100, 200, 300])
        let single = Push(into: singleBuffer).contramap(with: weights) { input, weight in
            input + weight
        }
        let multi = Push(into: multiBuffer).contramap(with: weights, offsets) {
            input, weight, offset in
            input * weight + offset
        }
        let input = Pull(from: [1, 2, 3])
        await single.drain(from: input, using: Seq.self)
        await multi.drain(from: input, using: Seq.self)

        #expect(Array(singleBuffer) == [11, 22, 33])
        #expect(Array(multiBuffer) == [110, 240, 390])
    }

    @Test func contrazipRoutesPairComponents() async {
        let ints = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        let doubles = UnsafeMutableBufferPointer<Double>.allocate(capacity: 3)
        ints.initialize(repeating: 0)
        doubles.initialize(repeating: 0)
        defer {
            ints.deinitialize()
            ints.deallocate()
            doubles.deinitialize()
            doubles.deallocate()
        }

        let sink = contrazip(Push(into: ints), Push(into: doubles))
        let source = Pull(from: [(1, 1.5), (2, 2.5), (3, 3.5)])
        await sink.drain(from: source, using: Seq.self)

        #expect(Array(ints) == [1, 2, 3])
        #expect(Array(doubles) == [1.5, 2.5, 3.5])
    }

    @Test func contrazipRoutesTripleComponents() async {
        let first = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        let second = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        let third = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        for buffer in [first, second, third] {
            buffer.initialize(repeating: 0)
        }
        defer {
            for buffer in [first, second, third] {
                buffer.deinitialize()
                buffer.deallocate()
            }
        }

        let sink = contrazip(Push(into: first), Push(into: second), Push(into: third))
        let source = Pull(from: [(1, 10, 100), (2, 20, 200), (3, 30, 300)])
        await sink.drain(from: source, using: Seq.self)

        #expect(Array(first) == [1, 2, 3])
        #expect(Array(second) == [10, 20, 30])
        #expect(Array(third) == [100, 200, 300])
    }

    @Test func contrazipThenContramapSplitsEachValueOnce() async {
        let values = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        let squares = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        values.initialize(repeating: 0)
        squares.initialize(repeating: 0)
        defer {
            values.deinitialize()
            values.deallocate()
            squares.deinitialize()
            squares.deallocate()
        }

        let sink = contrazip(Push(into: values), Push(into: squares))
            .contramap { value in (value, value * value) }
        await sink.drain(from: Pull(from: [1, 2, 3]), using: Seq.self)

        #expect(Array(values) == [1, 2, 3])
        #expect(Array(squares) == [1, 4, 9])
    }

    @Test func alongsideAndOperatorFanOut() async {
        let a = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        let b = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        let c = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        let d = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        for buffer in [a, b, c, d] {
            buffer.initialize(repeating: 0)
        }
        defer {
            for buffer in [a, b, c, d] {
                buffer.deinitialize()
                buffer.deallocate()
            }
        }

        let named = Push(into: a).alongside(Push(into: b).contramap { $0 * 10 })
        let operated = Push(into: c) &&& Push(into: d).contramap { $0 * $0 }
        await named.drain(from: Pull(from: [1, 2, 3]), using: Seq.self)
        await operated.drain(from: Pull(from: [1, 2, 3]), using: Seq.self)

        #expect(Array(a) == [1, 2, 3])
        #expect(Array(b) == [10, 20, 30])
        #expect(Array(c) == [1, 2, 3])
        #expect(Array(d) == [1, 4, 9])
    }

    @Test func chainedFanOutConsumesBranchesFromLeftToRight() async {
        let events = Mutex<[String]>([])
        let shape = Shape<1>([2])
        let first = Push<1, Never, Int>(shape: shape) { _, value in
            events.withLock { $0.append("first \(value)") }
        }
        let second = Push<1, Never, Int>(shape: shape) { _, value in
            events.withLock { $0.append("second \(value)") }
        }
        let third = Push<1, Never, Int>(shape: shape) { _, value in
            events.withLock { $0.append("third \(value)") }
        }

        let sink = first &&& second &&& third
        await sink.drain(from: Pull(from: [10, 20]), using: Seq.self)

        #expect(events.withLock { $0 } == [
            "first 10", "second 10", "third 10",
            "first 20", "second 20", "third 20",
        ])
    }

    @Test func multiInputCombinatorsRequireExactShapeEquality() async {
        await #expect(processExitsWith: .failure) {
            let a = Push(shape: Shape<2>([2, 3])) { (_: Index<2>, _: Int) in }
            let b = Push(shape: Shape<2>([3, 2])) { (_: Index<2>, _: Int) in }
            _ = a.alongside(b)
        }
        await #expect(processExitsWith: .failure) {
            let a = Push(shape: Shape<2>([2, 3])) { (_: Index<2>, _: Int) in }
            let b = Push(shape: Shape<2>([3, 2])) { (_: Index<2>, _: Int) in }
            _ = contrazip(a, b)
        }
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape<2>([2, 3])) { (_: Index<2>) in 1 }
            let sink = Push(shape: Shape<2>([3, 2])) { (_: Index<2>, _: Int) in }
            _ = sink.contramap(with: source, +)
        }
        await #expect(processExitsWith: .failure) {
            let a = Pull(shape: Shape<2>([2, 3])) { (_: Index<2>) in 1 }
            let b = Pull(shape: Shape<2>([3, 2])) { (_: Index<2>) in 2 }
            let sink = Push(shape: Shape<2>([2, 3])) { (_: Index<2>, _: Int) in }
            _ = sink.contramap(with: a, b) { input, x, y in input + x + y }
        }
    }
}
