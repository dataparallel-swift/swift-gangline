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

private final class ExpansionBuffers {
    let offsets: [Int]
    let ids: UnsafeMutableBufferPointer<Int>
    let output: UnsafeMutableBufferPointer<Double>

    init(count: Int, segments: Int, skewed: Bool) {
        // In the skewed case all but the last segment have one member.
        offsets = (0 ... segments).map { segment in
            segment == segments ? count : (skewed ? segment : segment * count / segments)
        }
        ids = .allocate(capacity: count)
        output = .allocate(capacity: count)
        ids.initialize(repeating: -1)
        output.initialize(repeating: .nan)
        _ = prepareIDs()
    }

    deinit {
        ids.deinitialize(); ids.deallocate()
        output.deinitialize(); output.deallocate()
    }

    @inline(never)
    func prepareIDs() -> Double {
        for segment in 0 ..< offsets.count - 1 {
            for element in offsets[segment] ..< offsets[segment + 1] {
                ids[element] = segment
            }
        }
        return Double(ids[0] + ids[ids.count - 1])
    }

    var means: Pull<1, Never, Double> {
        let boundaries = offsets
        return Pull(shape: Shape(boundaries.count - 1)) { index in
            let segment = index[0]
            return Double((segment & 255) + 1) / Double(boundaries[segment + 1] - boundaries[segment])
        }
    }

    func expectedValue(_ segment: Int) -> Double {
        Double((segment & 255) + 1) / Double(offsets[segment + 1] - offsets[segment])
    }

    var checksum: Double {
        output[0] + output[output.count - 1]
    }
}

@inline(__always)
private func searchedExpansion(_ buffers: ExpansionBuffers) -> Pull<1, Never, Double> {
    buffers.means.expand(offsets: Pull(from: buffers.offsets), to: buffers.output.count)
}

@inline(__always)
private func gatheredExpansion(_ buffers: ExpansionBuffers) -> Pull<1, Never, Double> {
    let ids = Pull(from: UnsafeBufferPointer(buffers.ids))
    return gather(buffers.means, shape: Shape(buffers.output.count)) { index in
        Index(ids.produce(at: index))
    }
}

@inline(never)
private func expandBySearch(_ buffers: ExpansionBuffers) -> Double {
    searchedExpansion(buffers).drain(into: buffers.output, using: .sequential())
    return buffers.checksum
}

@inline(never)
private func expandBySearch(_ buffers: ExpansionBuffers, tasks: Int) async -> Double {
    await searchedExpansion(buffers).drain(into: buffers.output, using: .parallel(), with: .init(maximumTaskCount: tasks))
    return buffers.checksum
}

@inline(never)
private func expandByGather(_ buffers: ExpansionBuffers) -> Double {
    gatheredExpansion(buffers).drain(into: buffers.output, using: .sequential())
    return buffers.checksum
}

@inline(never)
private func expandByGather(_ buffers: ExpansionBuffers, tasks: Int) async -> Double {
    await gatheredExpansion(buffers).drain(into: buffers.output, using: .parallel(), with: .init(maximumTaskCount: tasks))
    return buffers.checksum
}

@inline(never)
private func expandByFill(_ buffers: ExpansionBuffers) -> Double {
    buffers.means.expand(offsets: Pull(from: buffers.offsets), into: Push(into: buffers.output), using: .sequential())
    return buffers.checksum
}

@inline(never)
private func expandByFill(_ buffers: ExpansionBuffers, tasks: Int) async -> Double {
    await buffers.means.expand(
        offsets: Pull(from: buffers.offsets), into: Push(into: buffers.output),
        using: .parallel(), with: .init(maximumTaskCount: tasks)
    )
    return buffers.checksum
}

func makeSegmentedExpansionBenchmarks(count: Int, taskCount: Int) -> [Benchmark] {
    var benchmarks: [Benchmark] = []
    for (requestedSegments, skewed) in [(128, false), (4096, false), (4096, true)] {
        let segments = min(count, requestedSegments)
        let buffers = ExpansionBuffers(count: count, segments: segments, skewed: skewed)
        let prefix = "segmented expand / \(segments) / \(skewed ? "skewed" : "balanced")"
        benchmarks.append(Benchmark(
            name: "\(prefix) / prepare", elementCount: count, expected: Double(segments - 1),
            validate: {
                for segment in 0 ..< segments {
                    for element in buffers.offsets[segment] ..< buffers.offsets[segment + 1] {
                        precondition(buffers.ids[element] == segment, "prepared segment ID mismatch at \(element)")
                    }
                }
            }
        ) { buffers.prepareIDs() })

        let variants: [(String, () async -> Double)] = [
            ("search", { expandBySearch(buffers) }),
            ("gather", { expandByGather(buffers) }),
            ("fill", { expandByFill(buffers) }),
            ("Par lazy", { await expandBySearch(buffers, tasks: taskCount) }),
            ("Par IDs", { await expandByGather(buffers, tasks: taskCount) }),
            ("Par fill", { await expandByFill(buffers, tasks: taskCount) }),
        ]
        for (variant, run) in variants {
            benchmarks.append(Benchmark(
                name: "\(prefix) / \(variant)",
                elementCount: count, expected: buffers.expectedValue(0) + buffers.expectedValue(segments - 1),
                validate: {
                    defer { buffers.output.update(repeating: .nan) }
                    for segment in 0 ..< segments {
                        let expected = buffers.expectedValue(segment)
                        for element in buffers.offsets[segment] ..< buffers.offsets[segment + 1] {
                            precondition(buffers.output[element] == expected, "segmented expansion mismatch at \(element)")
                        }
                    }
                },
                run: run
            ))
        }
    }
    return benchmarks
}
