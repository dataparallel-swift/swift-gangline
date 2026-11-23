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

private enum ElementwiseFailure: Error, Equatable, Sendable {
    case rejected(Int)
}

private enum SourceMappingFailure: Error, Equatable, Sendable {
    case stopped(Int)
}

private enum SinkMappingFailure: Error, Equatable, Sendable {
    case refused(Int)
}

private enum UnifiedFailure: Error, Equatable, Sendable {
    case source(SourceMappingFailure)
    case sink(SinkMappingFailure)
}

@Suite("Element-wise typed failures")
struct ElementwiseFailureTests {
    @Test(arguments: (2 ... 6).flatMap { arity in (-1 ... arity).map { (arity, $0) } })
    func zipProducesOnceInOrderAndStopsAtFirstFailure(arity: Int, failingSource: Int) throws {
        let events = Mutex<[Int]>([])
        func source(_ ordinal: Int) -> Pull<1, ElementwiseFailure, Int> {
            Pull(shape: Shape(1)) { _ throws(ElementwiseFailure) in
                events.withLock { $0.append(ordinal) }
                if ordinal == failingSource {
                    throw .rejected(ordinal)
                }
                return ordinal
            }
        }
        let combined: Pull<1, ElementwiseFailure, Int> = switch arity {
        case 2:
            zip(source(0), source(1)).map { $0 + $1 }
        case 3:
            zip(source(0), source(1), source(2)).map { $0 + $1 + $2 }
        case 4:
            zip(source(0), source(1), source(2), source(3)).map { $0 + $1 + $2 + $3 }
        case 5:
            zip(source(0), source(1), source(2), source(3), source(4)).map { $0 + $1 + $2 + $3 + $4 }
        default:
            zip(source(0), source(1), source(2), source(3), source(4), source(5))
                .map { $0 + $1 + $2 + $3 + $4 + $5 }
        }
        let zipped = combined.map { value throws(ElementwiseFailure) in
            events.withLock { $0.append(arity) }
            if failingSource == arity {
                throw .rejected(arity)
            }
            return value
        }

        #expect(events.withLock { $0 }.isEmpty)
        if failingSource < 0 {
            #expect(try zipped.produce(at: Index(0)) == arity * (arity - 1) / 2)
            #expect(events.withLock { $0 } == Array(0 ... arity))
        } else {
            #expect(throws: ElementwiseFailure.rejected(failingSource)) {
                try zipped.produce(at: Index(0))
            }
            #expect(events.withLock { $0 } == Array(0 ... failingSource))
        }
    }

    @Test func pullMapErrorTransformsTypedFailure() {
        let source = Pull<1, SourceMappingFailure, Int>(shape: Shape(3)) {
            (index: Index<1>) throws(SourceMappingFailure) -> Int in
            if index[0] == 1 {
                throw .stopped(index[0])
            }
            return index[0]
        }
        let mapped = source.mapError { UnifiedFailure.source($0) }

        #expect(throws: UnifiedFailure.source(.stopped(1))) {
            let _: [Int] = try Array(mapped, using: .sequential())
        }
    }

    @Test func pushMapErrorTransformsTypedFailure() {
        let source = Pull<1, UnifiedFailure, Int>(shape: Shape(3)) { $0[0] }
        let sink = Push<1, SinkMappingFailure, Int>(shape: Shape(3)) {
            (index: Index<1>, value: Int) throws(SinkMappingFailure) in
            if index[0] == 2 {
                throw .refused(value)
            }
        }
        let mapped = sink.mapError { UnifiedFailure.sink($0) }

        #expect(throws: UnifiedFailure.sink(.refused(2))) {
            try mapped.drain(from: source, using: .sequential())
        }
    }

    @Test func setFailureTypeEnablesThrowingMap() {
        let source: Pull<1, ElementwiseFailure, Int> = Pull(from: [1, 2, 3])
            .setFailureType(to: ElementwiseFailure.self)
        let mapped: Pull<1, ElementwiseFailure, Int> = source.map {
            (value: Int) throws(ElementwiseFailure) -> Int in
            if value == 2 {
                throw .rejected(value)
            }
            return value * 10
        }

        #expect(throws: ElementwiseFailure.rejected(2)) {
            let _: [Int] = try Array(mapped, using: .sequential())
        }
    }

    @Test func setFailureTypeEnablesThrowingContramap() {
        let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: 3)
        buffer.initialize(repeating: 0)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }

        let base: Push<1, ElementwiseFailure, Int> = Push(into: buffer)
            .setFailureType(to: ElementwiseFailure.self)
        let sink = base.contramap { (value: Int) throws(ElementwiseFailure) -> Int in
            if value == 2 {
                throw .rejected(value)
            }
            return value * 10
        }
        let source: Pull<1, ElementwiseFailure, Int> = Pull(from: [1, 2, 3])
            .setFailureType(to: ElementwiseFailure.self)

        #expect(throws: ElementwiseFailure.rejected(2)) {
            try sink.drain(from: source, using: .sequential())
        }

        #expect(Array(buffer) == [10, 0, 0])
    }

    @Test(arguments: (1 ... 5).flatMap { count in (-1 ... count + 1).map { (count, $0) } })
    func indexDependentContramapStopsAtFirstFailure(auxiliaryCount: Int, failingStage: Int) throws {
        let events = Mutex<[Int]>([])
        let shape = Shape(2, 3)
        func source(_ ordinal: Int) -> Pull<2, ElementwiseFailure, Int> {
            Pull(shape: shape) { index throws(ElementwiseFailure) in
                #expect(index == Index(1, 2))
                events.withLock { $0.append(ordinal) }
                if ordinal == failingStage {
                    throw .rejected(ordinal)
                }
                return ordinal + 1
            }
        }
        let expected = (1 ... auxiliaryCount).reduce(7) { $0 * 10 + $1 }
        let transform: @Sendable (Int, [Int]) throws(ElementwiseFailure) -> Int = { input, values throws(ElementwiseFailure) in
            events.withLock { $0.append(auxiliaryCount) }
            if failingStage == auxiliaryCount {
                throw .rejected(auxiliaryCount)
            }
            return values.reduce(input) { $0 * 10 + $1 }
        }
        let destination = Push<2, ElementwiseFailure, Int>(shape: shape) { index, value throws(ElementwiseFailure) in
            #expect(index == Index(1, 2))
            #expect(value == expected)
            events.withLock { $0.append(auxiliaryCount + 1) }
            if failingStage == auxiliaryCount + 1 {
                throw .rejected(auxiliaryCount + 1)
            }
        }
        let sink: Push<2, ElementwiseFailure, Int> = switch auxiliaryCount {
        case 1:
            destination.contramap(with: source(0)) { input, a throws(ElementwiseFailure) in
                try transform(input, [a])
            }
        case 2:
            destination.contramap(with: source(0), source(1)) { input, a, b throws(ElementwiseFailure) in
                try transform(input, [a, b])
            }
        case 3:
            destination.contramap(with: source(0), source(1), source(2)) { input, a, b, c throws(ElementwiseFailure) in
                try transform(input, [a, b, c])
            }
        case 4:
            destination.contramap(with: source(0), source(1), source(2), source(3)) {
                input, a, b, c, d throws(ElementwiseFailure) in try transform(input, [a, b, c, d])
            }
        default:
            destination.contramap(with: source(0), source(1), source(2), source(3), source(4)) {
                input, a, b, c, d, e throws(ElementwiseFailure) in try transform(input, [a, b, c, d, e])
            }
        }
        #expect(sink.shape == shape)
        #expect(events.withLock { $0 }.isEmpty)

        if failingStage < 0 {
            try sink.consume(7, at: Index(1, 2))
            #expect(events.withLock { $0 } == Array(0 ... auxiliaryCount + 1))
        } else {
            #expect(throws: ElementwiseFailure.rejected(failingStage)) { try sink.consume(7, at: Index(1, 2)) }
            #expect(events.withLock { $0 } == Array(0 ... failingStage))
        }
    }

    @Test func alongsideSkipsSecondSinkWhenFirstThrows() {
        let events = Mutex<[String]>([])
        let first = Push<1, ElementwiseFailure, Int>(shape: Shape(1)) {
            (_: Index<1>, value: Int) throws(ElementwiseFailure) in
            events.withLock { $0.append("first") }
            throw .rejected(value)
        }
        let second = Push<1, ElementwiseFailure, Int>(shape: Shape(1)) { _, _ in
            events.withLock { $0.append("second") }
        }
        let combined = first.alongside(second)

        #expect(throws: ElementwiseFailure.rejected(7)) {
            try combined.consume(7, at: Index([0]))
        }
        #expect(events.withLock { $0 } == ["first"])
    }

    @Test(arguments: (2 ... 6).flatMap { arity in (-1 ..< arity).map { (arity, $0) } })
    func contrazipConsumesOnceInOrderAndStopsAtFirstFailure(arity: Int, failingSink: Int) throws {
        let events = Mutex<[Int]>([])
        let shape = Shape(2, 3)
        func destination(_ ordinal: Int) -> Push<2, ElementwiseFailure, Int> {
            Push(shape: shape) { index, value throws(ElementwiseFailure) in
                #expect(index == Index(1, 2))
                #expect(value == 10 + ordinal)
                events.withLock { $0.append(ordinal) }
                if ordinal == failingSink {
                    throw .rejected(ordinal)
                }
            }
        }
        let combined: Push<2, ElementwiseFailure, Int> = switch arity {
        case 2:
            contrazip(destination(0), destination(1)).contramap { ($0, $0 + 1) }
        case 3:
            contrazip(destination(0), destination(1), destination(2)).contramap { ($0, $0 + 1, $0 + 2) }
        case 4:
            contrazip(destination(0), destination(1), destination(2), destination(3))
                .contramap { ($0, $0 + 1, $0 + 2, $0 + 3) }
        case 5:
            contrazip(destination(0), destination(1), destination(2), destination(3), destination(4))
                .contramap { ($0, $0 + 1, $0 + 2, $0 + 3, $0 + 4) }
        default:
            contrazip(destination(0), destination(1), destination(2), destination(3), destination(4), destination(5))
                .contramap { ($0, $0 + 1, $0 + 2, $0 + 3, $0 + 4, $0 + 5) }
        }
        #expect(combined.shape == shape)
        #expect(events.withLock { $0 }.isEmpty)
        if failingSink < 0 {
            try combined.consume(10, at: Index(1, 2))
            #expect(events.withLock { $0 } == Array(0 ..< arity))
        } else {
            #expect(throws: ElementwiseFailure.rejected(failingSink)) { try combined.consume(10, at: Index(1, 2)) }
            #expect(events.withLock { $0 } == Array(0 ... failingSink))
        }
    }
}
