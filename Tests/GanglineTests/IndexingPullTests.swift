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

@Suite("Indexing Pull combinators")
struct IndexingPullTests {
    @Test func gatherChangesRankAndRemainsLazy() {
        let mappings = Mutex(0)
        let source = Pull(shape: Shape(2, 3)) { index in
            index[0] * 10 + index[1]
        }
        let gathered: Pull<1, Never, Int> = gather(source, shape: Shape(3)) { index in
            mappings.withLock { $0 += 1 }
            return Index(1, 2 - index[0])
        }

        #expect(mappings.withLock { $0 } == 0)
        #expect(gathered.shape == Shape(3))
        #expect(Array(gathered, using: .sequential()) == [12, 11, 10])
        #expect(mappings.withLock { $0 } == 3)
    }

    @Test func rectangularSliceRebasesEveryDimension() {
        let source = Pull(shape: Shape(3, 4)) { index in
            index[0] * 10 + index[1]
        }
        let sliced = source.slice(from: Index([1, 1]), shape: Shape(2, 2))

        #expect(sliced.shape == Shape(2, 2))
        #expect(Array(sliced, using: .sequential()) == [11, 12, 21, 22])
    }

    @Test func sliceSupportsScalarAndBoundaryEmptyViews() {
        let scalar = Pull(shape: Shape()) { _ in 42 }
            .slice(from: Index([]), shape: Shape())
        let empty = Pull(shape: Shape(3, 4)) { _ in 1 }
            .slice(from: Index([3, 4]), shape: Shape(0, 0))

        #expect(Array(scalar, using: .sequential()) == [42])
        #expect(Array(empty, using: .sequential()).isEmpty)
    }

    @Test func rankOneSliceAcceptsRangeExpressions() {
        let source = Pull(from: Array(0 ..< 10))

        #expect(Array(source.slice(2 ..< 5), using: .sequential()) == [2, 3, 4])
        #expect(Array(source.slice(7...), using: .sequential()) == [7, 8, 9])
        #expect(Array(source.slice(..<3), using: .sequential()) == [0, 1, 2])
    }

    @Test func concatRoutesAlongAnyAxis() {
        let top = Pull(shape: Shape(1, 2)) { $0[1] }
        let bottom = Pull(shape: Shape(2, 2)) { 10 + $0[0] * 10 + $0[1] }
        let rows = concat(top, bottom, along: 0)

        let left = Pull(shape: Shape(2, 1)) { $0[0] * 10 }
        let right = Pull(shape: Shape(2, 2)) { $0[0] * 10 + $0[1] + 1 }
        let columns = concat(left, right, along: 1)

        #expect(rows.shape == Shape(3, 2))
        #expect(Array(rows, using: .sequential()) == [0, 1, 10, 11, 20, 21])
        #expect(columns.shape == Shape(2, 3))
        #expect(Array(columns, using: .sequential()) == [0, 1, 2, 10, 11, 12])
    }

    @Test(arguments: [([1, 2], [3, 4, 5]), ([], [3, 4]), ([1, 2], []), ([], [])])
    func rankOneConcatUsesAxisZero(leading: [Int], trailing: [Int]) {
        let result = concat(Pull(from: leading), Pull(from: trailing))

        #expect(result.shape == Shape(leading.count + trailing.count))
        #expect(Array(result, using: .sequential()) == leading + trailing)
    }

    @Test(arguments: [0, 1, 3])
    func splitCreatesDisjointAxisViews(position: Int) {
        let source = Pull(shape: Shape(2, 3)) {
            $0[0] * 10 + $0[1]
        }
        let parts = source.split(along: 1, at: position)

        #expect(parts.lower.shape == Shape(2, position))
        #expect(parts.upper.shape == Shape(2, 3 - position))
        #expect(Array(parts.lower, using: .sequential()) == (0 ..< 2).flatMap { row in
            (0 ..< position).map { row * 10 + $0 }
        })
        #expect(Array(parts.upper, using: .sequential()) == (0 ..< 2).flatMap { row in
            (position ..< 3).map { row * 10 + $0 }
        })
    }

    @Test func rankOneSplitUsesAxisZero() {
        let (left, right) = Pull(from: [1, 2, 3, 4, 5]).split(at: 2)

        #expect(Array(left, using: .sequential()) == [1, 2])
        #expect(Array(right, using: .sequential()) == [3, 4, 5])
    }

    @Test func sliceValidatesItsRegion() async {
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape(2, 3)) { _ in 0 }
            _ = source.slice(from: Index([-1, 0]), shape: Shape(1, 1))
        }
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape(2, 3)) { _ in 0 }
            _ = source.slice(from: Index([1, 2]), shape: Shape(2, 2))
        }
        await #expect(processExitsWith: .failure) {
            _ = Pull(from: [1, 2, 3]).slice(1 ..< 4)
        }
    }

    @Test func concatValidatesAxesExtentsAndOverflow() async {
        await #expect(processExitsWith: .failure) {
            let a = Pull(shape: Shape(2, 2)) { _ in 0 }
            let b = Pull(shape: Shape(3, 3)) { _ in 0 }
            _ = concat(a, b, along: 0)
        }
        await #expect(processExitsWith: .failure) {
            let a = Pull(shape: Shape(2, 2)) { _ in 0 }
            let b = Pull(shape: Shape(2, 2)) { _ in 0 }
            _ = concat(a, b, along: 2)
        }
        await #expect(processExitsWith: .failure) {
            let a = Pull(shape: Shape(Int.max, 0)) { _ in 0 }
            let b = Pull(shape: Shape(1, 0)) { _ in 0 }
            _ = concat(a, b, along: 0)
        }
    }

    @Test func splitValidatesAxisAndPosition() async {
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape(2, 3)) { _ in 0 }
            _ = source.split(along: 2, at: 1)
        }
        await #expect(processExitsWith: .failure) {
            let source = Pull(shape: Shape(2, 3)) { _ in 0 }
            _ = source.split(along: 1, at: 4)
        }
    }
}
