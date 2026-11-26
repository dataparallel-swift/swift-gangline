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

func segmentMeanPullback(_ segmentCotangents: [Double], offsets boundaries: [Int], elementCount: Int) -> [Double] {
    let offsets = Pull(from: boundaries)
    let segments = Segments.offsets(offsets)
    let shares = zip(Pull(from: segmentCotangents), segments.ranges).map { seed, range in
        seed / Double(range.count)
    }
    let expanded = shares.expand(offsets: offsets, to: elementCount)
    return Array(expanded, using: .sequential())
}

// snippet.end

// snippet.direct

func writeSegmentShares(
    _ shares: Pull<1, Never, Double>, offsets: Pull<1, Never, Int>,
    into buffer: UnsafeMutableBufferPointer<Double>
) {
    shares.expand(offsets: offsets, into: Push(into: buffer), using: .sequential())
}

// snippet.end

@Test func segmentedExpansionExample() {
    let boundaries = [0, 2, 2, 5, 5, 6]
    let seeds = [6.0, .nan, -9, .nan, 8]
    var expected = [Double](repeating: 0, count: 6)
    for segment in seeds.indices {
        let start = boundaries[segment]
        let end = boundaries[segment + 1]
        for index in start ..< end {
            expected[index] = seeds[segment] / Double(end - start)
        }
    }
    #expect(segmentMeanPullback(seeds, offsets: boundaries, elementCount: 6) == expected)

    let offsets = Pull(from: boundaries)
    let shares = zip(Pull(from: seeds), Segments.offsets(offsets).ranges).map { seed, range in
        seed / Double(range.count)
    }
    var direct = [Double](repeating: .nan, count: expected.count)
    direct.withUnsafeMutableBufferPointer { buffer in
        writeSegmentShares(shares, offsets: offsets, into: buffer)
    }
    #expect(direct == expected)
}
