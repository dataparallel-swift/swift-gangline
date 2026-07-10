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

private enum IndexedFailure: Error, Equatable, Sendable {
    case rejected
}

@Suite("Indices")
struct IndicesTests {
    @Test func producesEveryIndexInRowMajorOrder() async {
        func acceptsNever(_ source: Pull<2, Never, Index<2>>) -> Pull<2, Never, Index<2>> {
            source
        }

        let shape = Shape<2>([2, 3])
        let source = acceptsNever(indices(shape: shape))
        let expected = [
            [0, 0], [0, 1], [0, 2],
            [1, 0], [1, 1], [1, 2],
        ]
        let actual = await Array(source, using: Seq.self)
            .map { [$0[0], $0[1]] }

        #expect(source.shape == shape)
        #expect(actual == expected)
    }

    @Test func supportsScalarAndEmptyShapes() async {
        let scalar = indices(shape: Shape<0>([]))
        let empty = indices(shape: Shape<2>([2, 0]))

        #expect(await Array(scalar, using: Seq.self).count == 1)
        #expect(await Array(empty, using: Seq.self).isEmpty)
    }

    @Test func indexedPairsEachElementWithItsIndex() async {
        let source = Pull(shape: Shape<2>([2, 2])) {
            $0[0] * 10 + $0[1]
        }
        let result = await Array(source.indexed(), using: Seq.self)

        #expect(result.count == 4)
        #expect(result[0].0[0] == 0)
        #expect(result[0].0[1] == 0)
        #expect(result[0].1 == 0)
        #expect(result[3].0[0] == 1)
        #expect(result[3].0[1] == 1)
        #expect(result[3].1 == 11)
    }

    @Test func indexedPreservesTypedFailures() {
        let source = Pull<1, IndexedFailure, Int>(shape: Shape([2])) {
            (index: Index<1>) throws(IndexedFailure) -> Int in
            guard index[0] == 0 else { throw .rejected }
            return 42
        }
        let result = source.indexed()

        #expect(result.shape == source.shape)
        #expect(throws: IndexedFailure.rejected) {
            try result.produce(at: [1])
        }
    }
}
