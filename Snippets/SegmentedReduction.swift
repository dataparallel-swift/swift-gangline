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

func segmentMeans() -> [Double] {
    let values = Pull(from: [2.0, 4, 6, 8, 10])
    let segments = Segments.offsets(Pull(from: [0, 2, 2, 5]))
    let sums = values.reduce(segments: segments, 0, +)
    let means = zip(sums, segments.ranges).map { sum, range in
        range.isEmpty ? 0 : sum / Double(range.count)
    }
    return Array(means, using: .sequential())
}

func segmentedRows() -> [Int] {
    let matrix = Pull(from: [1, 2, 3, 4, 5, 6]).reshape(to: Shape(2, 3))
    return Array(matrix.reduce(segments: .ranges(Pull(from: [0 ..< 2, 1 ..< 3])), 0, +), using: .sequential())
}

// snippet.end

@Test func segmentedReductionExamples() {
    #expect(segmentMeans() == [3, 0, 8])
    #expect(segmentedRows() == [3, 5, 9, 11])
}
