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
import GanglineMulticore
import GanglineSequential
import Synchronization
import Testing

@Suite("Element-wise Push combinators")
struct ElementwisePushTests {
    @Test func contramapTransformsBeforeConsumption() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let sink: Push<1, Never, Double> = Push(into: buffer).contramap {
            Int($0.rounded())
        }
        sink.drain(from: Pull(from: [1.4, 2.6, 3.5]), using: .sequential())

        #expect(Array(buffer) == [1, 3, 4])
    }

    @Test func indexDependentContramapSupportsOneAndTwoAuxiliarySources() {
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
        single.drain(from: input, using: .sequential())
        multi.drain(from: input, using: .sequential())

        #expect(Array(singleBuffer) == [11, 22, 33])
        #expect(Array(multiBuffer) == [110, 240, 390])
    }

    @Test func contrazipRoutesPairComponents() {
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
        sink.drain(from: source, using: .sequential())

        #expect(Array(ints) == [1, 2, 3])
        #expect(Array(doubles) == [1.5, 2.5, 3.5])
    }

    @Test func contrazipRoutesTripleComponents() {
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
        sink.drain(from: source, using: .sequential())

        #expect(Array(first) == [1, 2, 3])
        #expect(Array(second) == [10, 20, 30])
        #expect(Array(third) == [100, 200, 300])
    }

    @Test func contrazipThenContramapSplitsEachValueOnce() {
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
        sink.drain(from: Pull(from: [1, 2, 3]), using: .sequential())

        #expect(Array(values) == [1, 2, 3])
        #expect(Array(squares) == [1, 4, 9])
    }

    @Test(arguments: 4 ... 6)
    func widerContrazipsRouteFlatHeterogeneousTuples(arity: Int) async {
        let shape = Shape(2, 2)
        let ints = TestStorage(repeating: 0, count: 4)
        let doubles = TestStorage(repeating: 0.0, count: 4)
        let strings = TestStorage(repeating: "", count: 4)
        let bools = TestStorage(repeating: false, count: 4)
        let floats = TestStorage(repeating: Float(0), count: 4)
        let vectors = TestStorage(repeating: SIMD2<Int>.zero, count: 4)
        let a = ints.view(shape: shape).sink
        let b = doubles.view(shape: shape).sink
        let c = strings.view(shape: shape).sink
        let d = bools.view(shape: shape).sink
        let e = floats.view(shape: shape).sink
        let f = vectors.view(shape: shape).sink
        let sink: Push<2, Never, Int> = switch arity {
        case 4:
            contrazip(a, b, c, d).contramap { ($0, Double($0) + 0.5, "v\($0)", $0.isMultiple(of: 2)) }
        case 5:
            contrazip(a, b, c, d, e).contramap { ($0, Double($0) + 0.5, "v\($0)", $0.isMultiple(of: 2), Float($0) + 2) }
        default:
            contrazip(a, b, c, d, e, f).contramap {
                ($0, Double($0) + 0.5, "v\($0)", $0.isMultiple(of: 2), Float($0) + 2, SIMD2($0, -$0))
            }
        }
        #expect(sink.shape == shape)
        for offset in [0, 10] {
            let source = indices(shape: shape).map { shape.linearize($0) + offset }
            if offset == 0 {
                sink.drain(from: source, using: .sequential())
            } else {
                await sink.drain(from: source, using: .parallel())
            }
            for i in 0 ..< 4 {
                let value = i + offset
                #expect(ints[i] == value)
                #expect(doubles[i] == Double(value) + 0.5)
                #expect(strings[i] == "v\(value)")
                #expect(bools[i] == value.isMultiple(of: 2))
                #expect(floats[i] == (arity >= 5 ? Float(value) + 2 : 0))
                #expect(vectors[i] == (arity == 6 ? SIMD2(value, -value) : .zero))
            }
        }
    }

    @Test(arguments: 3 ... 5)
    func widerContramapsAcceptHeterogeneousAuxiliaries(auxiliaryCount: Int) async {
        let shape = Shape(2, 2)
        let output = TestStorage(repeating: "", count: 4)
        let destination = output.view(shape: shape).sink
        let a = indices(shape: shape).map { Double(shape.linearize($0)) + 0.5 }
        let b = fill(shape: shape, repeating: "v")
        let c = fill(shape: shape, repeating: true)
        let d = fill(shape: shape, repeating: Float(2))
        let e = fill(shape: shape, repeating: SIMD2<Int>(3, 4))
        let sink: Push<2, Never, Int> = switch auxiliaryCount {
        case 3:
            destination.contramap(with: a, b, c) { input, a, b, c in "\(b):\(Double(input) + a):\(c)" }
        case 4:
            destination.contramap(with: a, b, c, d) { input, a, b, c, d in "\(b):\(Double(input) + a + Double(d)):\(c)" }
        default:
            destination.contramap(with: a, b, c, d, e) { input, a, b, c, d, e in
                "\(b):\(Double(input + e[0] + e[1]) + a + Double(d)):\(c)"
            }
        }
        let source = indices(shape: shape).map { shape.linearize($0) }
        for parallel in [false, true] {
            if parallel {
                await sink.drain(from: source, using: .parallel())
            } else {
                sink.drain(from: source, using: .sequential())
            }
            let extra = auxiliaryCount == 3 ? 0.0 : auxiliaryCount == 4 ? 2.0 : 9.0
            for i in 0 ..< 4 {
                #expect(output[i] == "v:\(Double(i * 2) + 0.5 + extra):true")
            }
        }
    }

    @Test func widerSinkCombinatorsHandleScalarAndEmptyShapes() {
        let total = TestStorage(repeating: 0, count: 1)
        let scalar = Push<0, Never, Int>(shape: Shape()) { _, value in total[0] += value }
        contrazip(scalar, scalar, scalar, scalar).consume((1, 2, 3, 4), at: Index())
        contrazip(scalar, scalar, scalar, scalar, scalar).consume((1, 2, 3, 4, 5), at: Index())
        contrazip(scalar, scalar, scalar, scalar, scalar, scalar).consume((1, 2, 3, 4, 5, 6), at: Index())
        #expect(total[0] == 46)
        let auxiliary = fill(shape: Shape(), repeating: 2)
        scalar.contramap(with: auxiliary, auxiliary, auxiliary) { $0 + $1 + $2 + $3 }.consume(1, at: Index())
        scalar.contramap(with: auxiliary, auxiliary, auxiliary, auxiliary) { $0 + $1 + $2 + $3 + $4 }.consume(1, at: Index())
        scalar.contramap(with: auxiliary, auxiliary, auxiliary, auxiliary, auxiliary) { $0 + $1 + $2 + $3 + $4 + $5 }
            .consume(1, at: Index())
        #expect(total[0] == 73)

        let emptySource = Pull(shape: Shape(2, 0)) { _ -> Int in
            Issue.record("Empty sink composition must not produce an operand")
            return 0
        }
        let emptySink = Push<2, Never, Int>(shape: Shape(2, 0)) { _, _ in
            Issue.record("Empty sink composition must not consume a value")
        }
        contrazip(emptySink, emptySink, emptySink, emptySink).contramap { ($0, $0, $0, $0) }
            .drain(from: emptySource, using: .sequential())
        contrazip(emptySink, emptySink, emptySink, emptySink, emptySink).contramap { ($0, $0, $0, $0, $0) }
            .drain(from: emptySource, using: .sequential())
        contrazip(emptySink, emptySink, emptySink, emptySink, emptySink, emptySink).contramap { ($0, $0, $0, $0, $0, $0) }
            .drain(from: emptySource, using: .sequential())
        emptySink.contramap(with: emptySource, emptySource, emptySource) { $0 + $1 + $2 + $3 }
            .drain(from: emptySource, using: .sequential())
        emptySink.contramap(with: emptySource, emptySource, emptySource, emptySource) { $0 + $1 + $2 + $3 + $4 }
            .drain(from: emptySource, using: .sequential())
        emptySink.contramap(with: emptySource, emptySource, emptySource, emptySource, emptySource) { $0 + $1 + $2 + $3 + $4 + $5 }
            .drain(from: emptySource, using: .sequential())
    }

    @Test func widerSinkCombinatorsRequireExactShapeEquality() async {
        await #expect(processExitsWith: .failure) {
            let a = discard(shape: Shape(2, 3), as: Int.self)
            let b = discard(shape: Shape(3, 2), as: Int.self)
            _ = contrazip(a, a, a, b)
        }
        await #expect(processExitsWith: .failure) {
            let a = discard(shape: Shape(2, 3), as: Int.self)
            let b = discard(shape: Shape(3, 2), as: Int.self)
            _ = contrazip(a, a, a, a, b)
        }
        await #expect(processExitsWith: .failure) {
            let a = discard(shape: Shape(2, 3), as: Int.self)
            let b = discard(shape: Shape(3, 2), as: Int.self)
            _ = contrazip(a, a, a, a, a, b)
        }
        await #expect(processExitsWith: .failure) {
            let source = fill(shape: Shape(2, 3), repeating: 1)
            let wrong = fill(shape: Shape(3, 2), repeating: 1)
            _ = discard(shape: source.shape, as: Int.self).contramap(with: source, source, wrong) { $0 + $1 + $2 + $3 }
        }
        await #expect(processExitsWith: .failure) {
            let source = fill(shape: Shape(2, 3), repeating: 1)
            let wrong = fill(shape: Shape(3, 2), repeating: 1)
            _ = discard(shape: source.shape, as: Int.self).contramap(with: source, source, source, wrong) { $0 + $1 + $2 + $3 + $4 }
        }
        await #expect(processExitsWith: .failure) {
            let source = fill(shape: Shape(2, 3), repeating: 1)
            let wrong = fill(shape: Shape(3, 2), repeating: 1)
            _ = discard(shape: source.shape, as: Int.self).contramap(with: source, source, source, source, wrong) { $0 + $1 + $2 + $3 + $4 + $5 }
        }
    }

    @Test func alongsideAndOperatorFanOut() {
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
        named.drain(from: Pull(from: [1, 2, 3]), using: .sequential())
        operated.drain(from: Pull(from: [1, 2, 3]), using: .sequential())

        #expect(Array(a) == [1, 2, 3])
        #expect(Array(b) == [10, 20, 30])
        #expect(Array(c) == [1, 2, 3])
        #expect(Array(d) == [1, 4, 9])
    }

    @Test func chainedFanOutConsumesBranchesFromLeftToRight() {
        let events = Mutex<[String]>([])
        let shape = Shape(2)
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
        sink.drain(from: Pull(from: [10, 20]), using: .sequential())

        #expect(events.withLock { $0 } == [
            "first 10", "second 10", "third 10",
            "first 20", "second 20", "third 20",
        ])
    }

    @Test func multiInputCombinatorsRequireExactShapeEquality() async {
        await #expect(processExitsWith: .failure) {
            let a = Push(shape: Shape(2, 3)) { (_: Index<2>, _: Int) in }
            let b = Push(shape: Shape(3, 2)) { (_: Index<2>, _: Int) in }
            _ = a.alongside(b)
        }
        await #expect(processExitsWith: .failure) {
            let a = Push(shape: Shape(2, 3)) { (_: Index<2>, _: Int) in }
            let b = Push(shape: Shape(3, 2)) { (_: Index<2>, _: Int) in }
            _ = contrazip(a, b)
        }
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape(2, 3)) { (_: Index<2>) in 1 }
            let sink = Push(shape: Shape(3, 2)) { (_: Index<2>, _: Int) in }
            _ = sink.contramap(with: source, +)
        }
        await #expect(processExitsWith: .failure) {
            let a = Pull(shape: Shape(2, 3)) { (_: Index<2>) in 1 }
            let b = Pull(shape: Shape(3, 2)) { (_: Index<2>) in 2 }
            let sink = Push(shape: Shape(2, 3)) { (_: Index<2>, _: Int) in }
            _ = sink.contramap(with: a, b) { input, x, y in input + x + y }
        }
    }
}
