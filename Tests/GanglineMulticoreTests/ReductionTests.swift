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
import Testing

private struct Pair: Equatable, Sendable {
    let x: Int
    let y: Int
}

/// Test-only initialized column; callers coordinate disjoint access and joins.
private final class IntColumn: @unchecked Sendable {
    let elements: UnsafeMutableBufferPointer<Int>
    var count: Int {
        elements.count
    }

    init(repeating value: Int, count: Int) {
        elements = .allocate(capacity: count)
        elements.initialize(repeating: value)
    }

    subscript(index: Int) -> Int {
        get { elements[index] }
        set { elements[index] = newValue }
    }

    deinit {
        elements.deinitialize()
        elements.deallocate()
    }
}

private struct PairColumns: Sendable {
    let x: IntColumn
    let y: IntColumn

    init(repeating pair: Pair, count: Int) {
        x = IntColumn(repeating: pair.x, count: count)
        y = IntColumn(repeating: pair.y, count: count)
    }

    func view<let Rank: Int>(shape: Shape<Rank>) -> MutableStorageView<Rank, Pair> {
        precondition(shape.size == x.count && x.count == y.count)
        let source = Pull<Rank, Never, Pair>(shape: shape) { index in
            let offset = shape.linearize(index)
            return Pair(x: x[offset], y: y[offset])
        }
        let sink = Push<Rank, Never, Pair>(shape: shape) { index, pair in
            let offset = shape.linearize(index)
            x[offset] = pair.x
            y[offset] = pair.y
        }
        return MutableStorageView(source: source, sink: sink)
    }
}

@Suite("Multicore tree reduction")
struct MulticoreReductionTests {
    @Test(arguments: [1, 3, 8, 2048])
    func chunkedReductionWithCancellationAndUnboxedScratch(chunks: Int) async {
        let result = await Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            let shape = Shape(5, 5, 41)
            let source = Pull(shape: shape) { index in
                Pair(x: shape.linearize(index) + 1, y: 1)
            }
            let scratch = PairColumns(
                repeating: Pair(x: -1, y: -1),
                count: ReduceAllStrategy.chunked(chunkCount: chunks).scratchCount(for: shape.size)
            )
            let output = PairColumns(repeating: Pair(x: -1, y: -1), count: 1)
            await source.reduceAll(
                Pair(x: 10, y: 20),
                { lhs, rhs in Pair(x: lhs.x + rhs.x, y: lhs.y + rhs.y) },
                into: output.view(shape: Shape()).sink,
                scratch: scratch.view(shape: Shape(scratch.x.count)), strategy: .chunked(chunkCount: chunks),
                using: .parallel(), with: MulticoreContext(maximumTaskCount: 4)
            )
            return output.view(shape: Shape()).source.produce(at: Index([]))
        }.value
        #expect(result == Pair(x: 10 + 1025 * 1026 / 2, y: 1045))
    }

    @Test func reducesLargeOddInput() async {
        let count = 1025
        let source = Pull(shape: Shape(count)) { $0[0] + 1 }

        let scratch = PairColumns(repeating: Pair(x: 0, y: 0), count: ReduceAllStrategy.tree.scratchCount(for: count))
        let output = PairColumns(repeating: Pair(x: 0, y: 0), count: 1)
        let pairedSource = source.map { Pair(x: $0, y: $0) }
        await pairedSource.reduceAll(
            Pair(x: 0, y: 0),
            { lhs, rhs in Pair(x: lhs.x + rhs.x, y: lhs.y + rhs.y) },
            into: output.view(shape: Shape()).sink,
            scratch: scratch.view(shape: Shape(scratch.x.count)),
            strategy: .tree, using: .parallel(),
            with: MulticoreContext(maximumTaskCount: 8)
        )

        #expect(output.x[0] == count * (count + 1) / 2)
    }

    @Test func acceptsUnboxedStructOfArraysScratchAndOutput() async {
        let count = 127
        let source = Pull(shape: Shape(count)) { index in
            Pair(x: index[0] + 1, y: 1)
        }
        let scratch = PairColumns(
            repeating: Pair(x: 0, y: 0),
            count: ReduceAllStrategy.tree.scratchCount(for: count)
        )
        let output = PairColumns(repeating: Pair(x: -1, y: -1), count: 1)

        await source.reduceAll(
            Pair(x: 0, y: 0),
            { lhs, rhs in Pair(x: lhs.x + rhs.x, y: lhs.y + rhs.y) },
            into: output.view(shape: Shape()).sink,
            scratch: scratch.view(shape: Shape(scratch.x.count)),
            strategy: .tree, using: .parallel(),
            with: MulticoreContext(maximumTaskCount: 8)
        )

        #expect(output.view(shape: Shape()).source.produce(at: Index([])) == Pair(
            x: count * (count + 1) / 2,
            y: count
        ))
    }
}
