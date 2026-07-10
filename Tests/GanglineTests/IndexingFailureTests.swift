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

private enum IndexingFailure: Error, Equatable, Sendable {
    case rejected(Int)
}

@Suite("Indexing typed failures")
struct IndexingFailureTests {
    @Test func gatherIndexMappingMayThrowSharedFailure() async {
        let source = Pull(from: [10, 20, 30])
            .setFailureType(to: IndexingFailure.self)
        let gathered = gather(source, shape: Shape<1>([3])) {
            (index: Index<1>) throws(IndexingFailure) -> Index<1> in
            if index[0] == 1 {
                throw .rejected(index[0])
            }
            return index
        }

        await #expect(throws: IndexingFailure.rejected(1)) {
            let _: [Int] = try await Array(gathered, using: Seq.self)
        }
    }

    @Test func slicePreservesSourceFailure() async {
        let source = Pull<2, IndexingFailure, Int>(shape: Shape([2, 2])) {
            (index: Index<2>) throws(IndexingFailure) -> Int in
            if index[0] == 1 && index[1] == 1 {
                throw .rejected(11)
            }
            return index[0] * 10 + index[1]
        }
        let sliced = source.slice(from: [1, 1], shape: Shape([1, 1]))

        await #expect(throws: IndexingFailure.rejected(11)) {
            let _: [Int] = try await Array(sliced, using: Seq.self)
        }
    }

    @Test func shiftedPreservesDestinationFailure() {
        let destination = Push<2, IndexingFailure, Int>(shape: Shape([2, 2])) {
            (index: Index<2>, _: Int) throws(IndexingFailure) in
            if index[0] == 1 && index[1] == 1 {
                throw .rejected(11)
            }
        }
        let shifted = destination.shifted(by: [1, 1], shape: Shape([1, 1]))

        #expect(throws: IndexingFailure.rejected(11)) {
            try shifted.consume(0, at: [0, 0])
        }
    }
}
