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
    @Test(arguments: [(2, 0), (2, 1), (3, 0), (3, 1), (3, 2)])
    func zipSkipsSourcesAndMapAfterFailure(arity: Int, failingSource: Int) {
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
        let zipped: Pull<1, ElementwiseFailure, Int> = arity == 2
            ? zip(source(0), source(1)).map { values throws(ElementwiseFailure) in
                events.withLock { $0.append(3) }
                return values.0 + values.1
            }
            : zip(source(0), source(1), source(2)).map {
                (values: (Int, Int, Int)) throws(ElementwiseFailure) in
                events.withLock { $0.append(3) }
                return values.0 + values.1 + values.2
            }

        #expect(throws: ElementwiseFailure.rejected(failingSource)) {
            try zipped.produce(at: Index(0))
        }
        #expect(events.withLock { $0 } == Array(0 ... failingSource))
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

    @Test func zipThenMapEvaluatesLeftToRight() throws {
        let events = Mutex<[String]>([])
        let a = Pull<1, ElementwiseFailure, Int>(shape: Shape(1)) { _ in
            events.withLock { $0.append("a") }
            return 1
        }
        let b = Pull<1, ElementwiseFailure, Int>(shape: Shape(1)) { _ in
            events.withLock { $0.append("b") }
            return 2
        }
        let zipped = zip(a, b).map {
            (pair: (Int, Int)) throws(ElementwiseFailure) -> Int in
            events.withLock { $0.append("merge") }
            return pair.0 + pair.1
        }

        #expect(try Array(zipped, using: .sequential()) == [3])
        #expect(events.withLock { $0 } == ["a", "b", "merge"])
    }

    @Test func indexDependentContramapEvaluatesLeftToRight() throws {
        let events = Mutex<[String]>([])
        let a = Pull<1, ElementwiseFailure, Int>(shape: Shape(1)) { _ in
            events.withLock { $0.append("a") }
            return 1
        }
        let b = Pull<1, ElementwiseFailure, Int>(shape: Shape(1)) { _ in
            events.withLock { $0.append("b") }
            return 2
        }
        let destination = Push<1, ElementwiseFailure, Int>(shape: Shape(1)) { _, _ in
            events.withLock { $0.append("sink") }
        }
        let sink = destination.contramap(with: a, b) {
            (input: Int, a: Int, b: Int) throws(ElementwiseFailure) -> Int in
            events.withLock { $0.append("transform") }
            return input + a + b
        }

        try sink.consume(3, at: Index([0]))

        #expect(events.withLock { $0 } == ["a", "b", "transform", "sink"])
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

    @Test func contrazipSkipsLaterSinksWhenOneThrows() {
        let events = Mutex<[String]>([])
        let first = Push<1, ElementwiseFailure, Int>(shape: Shape(1)) { _, _ in
            events.withLock { $0.append("first") }
        }
        let second = Push<1, ElementwiseFailure, Int>(shape: Shape(1)) {
            (_: Index<1>, value: Int) throws(ElementwiseFailure) in
            events.withLock { $0.append("second") }
            throw .rejected(value)
        }
        let third = Push<1, ElementwiseFailure, Int>(shape: Shape(1)) { _, _ in
            events.withLock { $0.append("third") }
        }
        let combined = contrazip(first, second, third)

        #expect(throws: ElementwiseFailure.rejected(8)) {
            try combined.consume((7, 8, 9), at: Index([0]))
        }
        #expect(events.withLock { $0 } == ["first", "second"])
    }
}
