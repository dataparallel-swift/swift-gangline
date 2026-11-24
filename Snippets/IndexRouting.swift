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

func indexRouting() -> (
    center: [Int],
    columns: [Int],
    reversedRows: [Int],
    stacked: [Int]
) {
    let matrix = Pull(shape: Shape(3, 4)) { index in
        index[0] * 10 + index[1]
    }

    let center = matrix.slice(from: Index([1, 1]), shape: Shape(2, 2))
    let columns = matrix.transposed()
    let reversedRows = matrix.reversed(along: 0)
    let stacked = concat(center, center, along: 0)

    return (
        Array(center, using: .sequential()),
        Array(columns, using: .sequential()),
        Array(reversedRows, using: .sequential()),
        Array(stacked, using: .sequential())
    )
}

// snippet.end

// snippet.histogram

func weightedHistogram() -> [Double] {
    let contributions = Pull(from: [(2, 1.5), (0, 2.0), (2, 0.5), (1, 3.0)])
        .map { bin, weight in (Index(bin), weight) }
    var bins = [Double](repeating: 0, count: 3)
    bins.withUnsafeMutableBufferPointer { buffer in
        let storage = MutableStorageView(
            source: Pull(from: UnsafeBufferPointer(buffer)),
            sink: Push(into: buffer)
        )
        let accumulating = Push(into: storage, combining: +)
        let routed = scatter(into: accumulating, shape: contributions.shape)
        routed.drain(from: contributions, using: .sequential())
    }
    return bins
}

// snippet.end

@Test
func weightedHistogramExample() {
    #expect(weightedHistogram() == [2, 3, 2])
}

@Test
func indexRoutingExample() {
    let values = indexRouting()
    #expect(values.center == [11, 12, 21, 22])
    #expect(values.columns == [0, 10, 20, 1, 11, 21, 2, 12, 22, 3, 13, 23])
    #expect(values.reversedRows == [20, 21, 22, 23, 10, 11, 12, 13, 0, 1, 2, 3])
    #expect(values.stacked == [11, 12, 21, 22, 11, 12, 21, 22])
}
