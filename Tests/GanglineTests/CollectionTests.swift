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
import Testing

private enum CollectionFailure: Error {
    case unused
}

@Suite("Collection sources")
struct CollectionTests {
    @Test func rankOneInitializerInfersNeverAndRespectsStartIndex() {
        func acceptsNever(_ pull: Pull<1, Never, Int>) -> Pull<1, Never, Int> {
            pull
        }

        let collection = [0, 10, 20, 30][1...]
        let pull = acceptsNever(Pull(from: collection))

        #expect(pull.shape == Shape(3))
        #expect(pull.produce(at: Index([0])) == 10)
        #expect(pull.produce(at: Index([2])) == 30)
    }

    @Test func shapedInitializerUsesRowMajorIndexing() {
        let pull = Pull<2, Never, Int>(
            shape: Shape(2, 3),
            from: [10, 11, 12, 20, 21, 22]
        )

        #expect(pull.produce(at: Index([0, 2])) == 12)
        #expect(pull.produce(at: Index([1, 0])) == 20)
    }

    @Test func initializersPreserveExplicitFailureType() throws {
        let vector: Pull<1, CollectionFailure, Int> = Pull(from: [1, 2, 3])
        let matrix = Pull<2, CollectionFailure, Int>(
            shape: Shape(1, 2),
            from: [4, 5]
        )

        #expect(try vector.produce(at: Index([1])) == 2)
        #expect(try matrix.produce(at: Index([0, 1])) == 5)
    }

    @Test func shapedInitializerRequiresMatchingElementCount() async {
        await #expect(processExitsWith: .failure) {
            _ = Pull<2, Never, Int>(shape: Shape(2, 2), from: [1, 2, 3])
        }
    }
}
