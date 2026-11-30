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
import GanglineTestKit
import Testing

@Suite("Mutable storage views")
struct MutableStorageViewTests {
    @Test func bufferViewsShareLiveStorageInRowMajorOrder() {
        var values = [0, 1, 2, 3, 4, 5]
        values.withUnsafeMutableBufferPointer { buffer in
            let vector = MutableStorageView(buffer)
            let matrix = MutableStorageView(shape: Shape(2, 3), buffer: buffer)

            #expect(vector.shape == Shape(6))
            #expect(matrix.shape == Shape(2, 3))
            matrix.sink.consume(42, at: Index(1, 0))
            #expect(vector.source.produce(at: Index(3)) == 42)
            vector.sink.consume(17, at: Index(4))
            #expect(matrix.source.produce(at: Index(1, 1)) == 17)
        }
        #expect(values == [0, 1, 2, 42, 17, 5])
    }

    @Test func rejectsBufferCountMismatch() async {
        await #expect(processExitsWith: .failure) {
            var values = [0]
            values.withUnsafeMutableBufferPointer { buffer in
                _ = MutableStorageView(shape: Shape(2, 3), buffer: buffer)
            }
        }
    }

    @Test func copiesShareLiveStorage() {
        let storage = TestStorage(repeating: 0, count: 6)
        let view = storage.view(shape: Shape(2, 3))
        let copy = view

        #expect(view.shape == Shape(2, 3))
        copy.sink.consume(42, at: Index([1, 2]))
        #expect(view.source.produce(at: Index([1, 2])) == 42)
        view.sink.consume(17, at: Index([0, 1]))
        #expect(copy.source.produce(at: Index([0, 1])) == 17)
    }

    @Test func extractedSourceRetainsItsOwner() {
        weak var owner: TestStorage<Int>?
        var source: Pull<1, Never, Int>? = {
            let storage = TestStorage(repeating: 42, count: 1)
            owner = storage
            return storage.view(shape: Shape(1)).source
        }()

        #expect(owner != nil)
        #expect(source?.produce(at: Index([0])) == 42)
        source = nil
        #expect(owner == nil)
    }

    @Test func extractedSinkRetainsItsOwner() {
        weak var owner: TestStorage<Int>?
        var sink: Push<1, Never, Int>? = {
            let storage = TestStorage(repeating: 0, count: 1)
            owner = storage
            return storage.view(shape: Shape(1)).sink
        }()

        #expect(owner != nil)
        sink?.consume(42, at: Index([0]))
        #expect(owner?[0] == 42)
        sink = nil
        #expect(owner == nil)
    }

    @Test func supportsEmptyAndScalarViews() {
        let empty = TestStorage(repeating: 0, count: 0).view(shape: Shape(0, 4))
        #expect(empty.shape == Shape(0, 4))

        let scalar = TestStorage(repeating: 0, count: 1).view(shape: Shape())
        scalar.sink.consume(42, at: Index([]))
        #expect(scalar.source.produce(at: Index([])) == 42)
    }

    @Test func permitsDisjointWritesAndReuseAfterJoin() async {
        let shape = Shape(16, 16)
        let view = TestStorage(repeating: -1, count: shape.size).view(shape: shape)
        let input = indices(shape: shape).map { shape.linearize($0) }

        await view.sink.drain(from: input, using: ReferenceTaskGroupBackend())
        let first = await Array(view.source, using: ReferenceTaskGroupBackend())
        #expect(first == Array(0 ..< shape.size))

        await view.sink.drain(from: input.map { $0 + 1 }, using: ReferenceTaskGroupBackend())
        let second = await Array(view.source, using: ReferenceTaskGroupBackend())
        #expect(second == Array(1 ... shape.size))
    }

    @Test func rejectsMismatchedShapesEvenWithEqualElementCounts() async {
        await #expect(processExitsWith: .failure) {
            let source = fill(shape: Shape(2, 3), repeating: 0)
            let sink: Push<2, Never, Int> = discard(shape: Shape(3, 2))
            _ = MutableStorageView(source: source, sink: sink)
        }
    }
}
