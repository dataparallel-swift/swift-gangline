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

@Suite("Element-wise Pull combinators")
struct ElementwisePullTests {
    @Test func mapPreservesShapeAndTransformsElementType() {
        let source = Pull(shape: Shape<2>([2, 2])) { ix in
            ix[0] * 10 + ix[1]
        }

        let mapped: Pull<2, Never, String> = source.map { "v\($0)" }

        #expect(mapped.shape == source.shape)
        #expect(Array(mapped, using: .sequential()) == ["v0", "v1", "v10", "v11"])
    }

    @Test func mapIsLazy() {
        let evaluations = Mutex(0)
        let source = Pull(shape: Shape<1>([3])) { ix in
            evaluations.withLock { $0 += 1 }
            return ix[0]
        }

        let mapped = source.map { $0 * 2 }
        #expect(evaluations.withLock { $0 } == 0)

        #expect(Array(mapped, using: .sequential()) == [0, 2, 4])
        #expect(evaluations.withLock { $0 } == 3)
    }

    @Test func zipThenMapCombinesTwoAndThreeSources() {
        let shape = Shape<2>([2, 2])
        let a = Pull(shape: shape) { $0[0] * 10 + $0[1] }
        let b = Pull(shape: shape) { _ in 100 }
        let c = Pull(shape: shape) { _ in 1000 }

        let two = zip(a, b).map { a, b in a + b }
        let three = zip(a, b, c).map { a, b, c in a + b + c }

        #expect(two.shape == shape)
        #expect(three.shape == shape)
        #expect(Array(two, using: .sequential()) == [100, 101, 110, 111])
        #expect(Array(three, using: .sequential()) == [1100, 1101, 1110, 1111])
    }

    @Test func zipAndExplicitProjectionsProvideLazyTupleViews() {
        let evaluations = Mutex(0)
        let pairs = Pull(shape: Shape<1>([3])) { ix in
            evaluations.withLock { $0 += 1 }
            return (ix[0], ix[0] * 10)
        }
        let first = pairs.map { $0.0 }
        let second = pairs.map { $0.1 }

        #expect(Array(first, using: .sequential()) == [0, 1, 2])
        #expect(Array(second, using: .sequential()) == [0, 10, 20])
        #expect(evaluations.withLock { $0 } == 6)

        let paired: Pull<1, Never, (Int, Int)> = zip(first, second)
        let sums = paired.map { $0.0 + $0.1 }
        #expect(Array(sums, using: .sequential()) == [0, 11, 22])
    }

    @Test func combinatorsHandleScalarAndEmptyShapes() {
        let scalar = Pull(shape: Shape<0>([])) { _ in 21 }.map { $0 * 2 }
        let empty = zip(
            Pull(shape: Shape<1>([0])) { _ in 1 },
            Pull(shape: Shape<1>([0])) { _ in 2 }
        ).map { $0 + $1 }

        #expect(Array(scalar, using: .sequential()) == [42])
        #expect(Array(empty, using: .sequential()).isEmpty)
    }

    @Test func zipRequiresExactShapeEquality() async {
        await #expect(processExitsWith: .failure) {
            let a = Pull(shape: Shape<2>([2, 3])) { _ in 1 }
            let b = Pull(shape: Shape<2>([3, 2])) { _ in 2 }
            _ = zip(a, b)
        }
    }
}
