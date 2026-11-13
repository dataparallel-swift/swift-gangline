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

func rowMeans() -> [Double] {
    let matrix = Pull(from: [2, 4, 6, 8, 10, 12]).reshape(to: Shape(2, 3))
    let sums = matrix.reduce(0, +) // Last axis: Shape(2, 3) -> Shape(2).
    let means = sums.map { Double($0) / Double(matrix.shape.extent[1]) }
    return Array(means.reversed(), using: .sequential())
}

func columnTotals() -> [Int] {
    let matrix = Pull(from: [2, 4, 6, 8, 10, 12]).reshape(to: Shape(2, 3))
    return Array(matrix.reduce(along: 0, 0, +), using: .sequential())
}

// snippet.end

@Test func axisReductionExamples() {
    #expect(rowMeans() == [10, 4])
    #expect(columnTotals() == [10, 14, 18])
}
