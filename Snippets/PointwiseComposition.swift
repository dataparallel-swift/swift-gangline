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

// snippet.example

func pointwiseComposition() async -> [Int] {
    let a = Pull(from: [1, 2, 3])
    let b = Pull(from: [10, 20, 30])

    let sums = zip(a, b).map { a, b in a + b }
    // Produces [22, 44, 66].
    return await Array(sums.map { $0 * 2 }, using: Seq.self)
}

// snippet.end

@Test
func pointwiseCompositionExample() async {
    #expect(await pointwiseComposition() == [22, 44, 66])
}
