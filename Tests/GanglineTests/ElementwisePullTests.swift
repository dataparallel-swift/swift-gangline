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
    @Test func mapPreservesShapeAndTransformsElementType() async {
        let source = Pull(shape: Shape<2>([2, 2])) { ix in
            ix[0] * 10 + ix[1]
        }

        let mapped: Pull<2, Never, String> = source.map { "v\($0)" }

        #expect(mapped.shape == source.shape)
        #expect(await Array(mapped, using: Seq.self) == ["v0", "v1", "v10", "v11"])
    }

    @Test func mapIsLazy() async {
        let evaluations = Mutex(0)
        let source = Pull(shape: Shape<1>([3])) { ix in
            evaluations.withLock { $0 += 1 }
            return ix[0]
        }

        let mapped = source.map { $0 * 2 }
        #expect(evaluations.withLock { $0 } == 0)

        #expect(await Array(mapped, using: Seq.self) == [0, 2, 4])
        #expect(evaluations.withLock { $0 } == 3)
    }

    @Test func zipThenMapCombinesTwoAndThreeSources() async {
        let shape = Shape<2>([2, 2])
        let a = Pull(shape: shape) { $0[0] * 10 + $0[1] }
        let b = Pull(shape: shape) { _ in 100 }
        let c = Pull(shape: shape) { _ in 1000 }

        let two = zip(a, b).map { a, b in a + b }
        let three = zip(a, b, c).map { a, b, c in a + b + c }

        #expect(two.shape == shape)
        #expect(three.shape == shape)
        #expect(await Array(two, using: Seq.self) == [100, 101, 110, 111])
        #expect(await Array(three, using: Seq.self) == [1100, 1101, 1110, 1111])
    }

    @Test func zipAndExplicitProjectionsProvideLazyTupleViews() async {
        let evaluations = Mutex(0)
        let pairs = Pull(shape: Shape<1>([3])) { ix in
            evaluations.withLock { $0 += 1 }
            return (ix[0], ix[0] * 10)
        }
        let first = pairs.map { $0.0 }
        let second = pairs.map { $0.1 }

        #expect(await Array(first, using: Seq.self) == [0, 1, 2])
        #expect(await Array(second, using: Seq.self) == [0, 10, 20])
        #expect(evaluations.withLock { $0 } == 6)

        let paired: Pull<1, Never, (Int, Int)> = zip(first, second)
        let sums = paired.map { $0.0 + $0.1 }
        #expect(await Array(sums, using: Seq.self) == [0, 11, 22])
    }

    @Test func combinatorsHandleScalarAndEmptyShapes() async {
        let scalar = Pull(shape: Shape<0>([])) { _ in 21 }.map { $0 * 2 }
        let empty = zip(
            Pull(shape: Shape<1>([0])) { _ in 1 },
            Pull(shape: Shape<1>([0])) { _ in 2 }
        ).map { $0 + $1 }

        #expect(await Array(scalar, using: Seq.self) == [42])
        #expect(await Array(empty, using: Seq.self).isEmpty)
    }

    @Test func zipRequiresExactShapeEquality() async {
        await #expect(processExitsWith: .failure) {
            let a = Pull(shape: Shape<2>([2, 3])) { _ in 1 }
            let b = Pull(shape: Shape<2>([3, 2])) { _ in 2 }
            _ = zip(a, b)
        }
    }
}
