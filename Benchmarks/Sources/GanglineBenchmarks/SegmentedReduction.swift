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
import GanglineMulticore
import GanglineSequential

/// Input/offsets are immutable; each run exclusively writes disjoint output slots
/// and joins before validation or reuse. Buffers outlive all captured endpoints.
private final class SegmentBuffers: @unchecked Sendable {
    let input: UnsafeMutableBufferPointer<Double>
    let offsets: UnsafeMutableBufferPointer<Int>
    let output: UnsafeMutableBufferPointer<Double>
    let expected: [Double]

    init(count: Int, segments: Int, skewed: Bool) {
        input = .allocate(capacity: count)
        offsets = .allocate(capacity: segments + 1)
        output = .allocate(capacity: segments)
        for index in 0 ..< count {
            input.baseAddress!.advanced(by: index).initialize(to: Double(index & 255) * 0.125)
        }
        for segment in 0 ... segments {
            let boundary = segment == segments ? count : (skewed ? segment : segment * count / segments)
            offsets.baseAddress!.advanced(by: segment).initialize(to: boundary)
        }
        output.initialize(repeating: .nan)
        expected = (0 ..< segments).map { segment in
            var sum = 3.0
            let start = skewed ? segment : segment * count / segments
            let end = segment + 1 == segments ? count : (skewed ? segment + 1 : (segment + 1) * count / segments)
            for index in start ..< end {
                sum += Double(index & 255) * 0.125
            }
            return sum * 0.5 + 1
        }
    }

    deinit {
        input.deinitialize(); input.deallocate()
        offsets.deinitialize(); offsets.deallocate()
        output.deinitialize(); output.deallocate()
    }

    var checksum: Double {
        output[0] + output[output.count - 1]
    }
}

@inline(never)
private func segmentLibrary(_ buffers: SegmentBuffers) -> Double {
    let source = Pull(from: UnsafeBufferPointer(buffers.input))
    source.reduce(segments: .offsets(Pull(from: UnsafeBufferPointer(buffers.offsets))), 3.0, +)
        .map { $0 * 0.5 + 1 }.drain(into: buffers.output, using: .sequential())
    return buffers.checksum
}

@inline(never)
private func segmentLibrary(_ buffers: SegmentBuffers, tasks: Int) async -> Double {
    let source = Pull(from: UnsafeBufferPointer(buffers.input))
    await source.reduce(segments: .offsets(Pull(from: UnsafeBufferPointer(buffers.offsets))), 3.0, +)
        .map { $0 * 0.5 + 1 }
        .drain(into: buffers.output, using: .parallel(), with: MulticoreContext(maximumTaskCount: tasks))
    return buffers.checksum
}

@inline(__always)
private func segmentControlValue(_ buffers: SegmentBuffers, segment: Int) -> Double {
    var sum = 3.0
    for index in buffers.offsets[segment] ..< buffers.offsets[segment + 1] {
        sum += buffers.input[index]
    }
    return sum * 0.5 + 1
}

@inline(never)
private func segmentControl(_ buffers: SegmentBuffers) -> Double {
    for segment in 0 ..< buffers.output.count {
        buffers.output[segment] = segmentControlValue(buffers, segment: segment)
    }
    return buffers.checksum
}

@inline(never)
private func segmentControl(_ buffers: SegmentBuffers, tasks: Int) async -> Double {
    let count = buffers.output.count
    let chunks = min(count, tasks)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunks {
            let start = chunk * (count / chunks) + min(chunk, count % chunks)
            let end = start + count / chunks + (chunk < count % chunks ? 1 : 0)
            group.addTask {
                for segment in start ..< end {
                    buffers.output[segment] = segmentControlValue(buffers, segment: segment)
                }
            }
        }
    }
    return buffers.checksum
}

func makeSegmentedReductionBenchmarks(count: Int, taskCount: Int) -> [Benchmark] {
    var benchmarks: [Benchmark] = []
    for skewed in [false, true] {
        for parallel in [false, true] {
            for library in [true, false] {
                let buffers = SegmentBuffers(count: count, segments: min(count, 128), skewed: skewed)
                benchmarks.append(Benchmark(
                    name: "segmented reduce / \(skewed ? "skewed" : "balanced") / \(parallel ? "Par" : "Seq") / \(library ? "lib" : "raw")",
                    elementCount: count, expected: buffers.expected[0] + buffers.expected.last!,
                    validate: {
                        for index in buffers.expected.indices {
                            precondition(buffers.output[index] == buffers.expected[index], "segmented reduction mismatch at \(index)")
                        }
                    }
                ) {
                    if library {
                        return parallel ? await segmentLibrary(buffers, tasks: taskCount) : segmentLibrary(buffers)
                    }
                    return parallel ? await segmentControl(buffers, tasks: taskCount) : segmentControl(buffers)
                })
            }
        }
    }
    return benchmarks
}
