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

// snippet.example
import Gangline
import GanglineMulticore
import GanglineSequential
import Testing

func sequentialValues() -> [Int] {
    let source = Pull(from: [1, 2, 3]).map { $0 * 10 }
    return Array(source, using: .sequential())
}

func parallelValues() async -> [Int] {
    let source = Pull(from: [1, 2, 3]).map { $0 * 10 }
    return await Array(source, using: .parallel(), with: MulticoreContext(maximumTaskCount: 2))
}

// snippet.end

@Test func backendSelectionExample() async {
    #expect(sequentialValues() == [10, 20, 30])
    #expect(await parallelValues() == [10, 20, 30])
}
