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

/// Input is read-only; each run owns its output slots and joins before reuse.
private final class AxisBuffers: @unchecked Sendable {
    let input: UnsafeMutableBufferPointer<Double>
    let output: UnsafeMutableBufferPointer<Double>

    init(inputCount: Int, outputCount: Int) {
        input = .allocate(capacity: inputCount)
        output = .allocate(capacity: outputCount)
        for offset in 0 ..< inputCount {
            input.baseAddress!.advanced(by: offset).initialize(to: axisInput(offset))
        }
        output.initialize(repeating: .nan)
    }

    deinit {
        input.deinitialize()
        input.deallocate()
        output.deinitialize()
        output.deallocate()
    }

    var checksum: Double {
        output[0] + output[output.count - 1]
    }
}

@inline(__always)
private func axisInput(_ offset: Int) -> Double {
    Double((offset & 255) - 127) * 0.125 + Double(offset % 7)
}

@inline(__always)
private func finishAxisSum(_ sum: Double) -> Double {
    sum * 0.5 + 1
}

private struct AxisLayout: Sendable {
    let rows: Int
    let columns: Int
    let rowStride: Int
    let columnStride: Int
    let foldCount: Int
    let foldStride: Int

    init(extents: [Int], axis: Int) {
        var strides = Array(repeating: 1, count: extents.count)
        for index in (0 ..< extents.count - 1).reversed() {
            strides[index] = strides[index + 1] * extents[index + 1]
        }
        let retained = extents.indices.filter { $0 != axis }
        rows = retained.count == 1 ? 1 : extents[retained[0]]
        columns = extents[retained.last!]
        rowStride = retained.count == 1 ? 0 : strides[retained[0]]
        columnStride = strides[retained.last!]
        foldCount = extents[axis]
        foldStride = strides[axis]
    }
}

@inline(never)
private func axisLibrary2(rows: Int, columns: Int, axis: Int, buffers: AxisBuffers) -> Double {
    let source = Pull(shape: Shape(rows, columns), from: UnsafeBufferPointer(buffers.input))
    source.reduce(along: axis, 3.0, +)
        .map(finishAxisSum)
        .drain(into: buffers.output, using: .sequential())
    return buffers.checksum
}

@inline(never)
private func axisLibrary2(rows: Int, columns: Int, axis: Int, buffers: AxisBuffers, tasks: Int) async -> Double {
    let source = Pull(shape: Shape(rows, columns), from: UnsafeBufferPointer(buffers.input))
    await source.reduce(along: axis, 3.0, +).map(finishAxisSum)
        .drain(into: buffers.output, using: .parallel(), with: MulticoreContext(maximumTaskCount: tasks))
    return buffers.checksum
}

@inline(never)
private func axisLibrary3(shape: Shape<3>, axis: Int, buffers: AxisBuffers) -> Double {
    let source = Pull(shape: shape, from: UnsafeBufferPointer(buffers.input))
    source.reduce(along: axis, 3.0, +)
        .map(finishAxisSum)
        .drain(into: buffers.output, using: .sequential())
    return buffers.checksum
}

@inline(never)
private func axisLibrary3(shape: Shape<3>, axis: Int, buffers: AxisBuffers, tasks: Int) async -> Double {
    let source = Pull(shape: shape, from: UnsafeBufferPointer(buffers.input))
    await source.reduce(along: axis, 3.0, +)
        .map(finishAxisSum)
        .drain(into: buffers.output, using: .parallel(), with: MulticoreContext(maximumTaskCount: tasks))
    return buffers.checksum
}

@inline(__always)
private func axisControlValue(row: Int, column: Int, layout: AxisLayout, buffers: AxisBuffers) -> Double {
    let base = row * layout.rowStride + column * layout.columnStride
    var result = 3.0
    for coordinate in 0 ..< layout.foldCount {
        result += buffers.input[base + coordinate * layout.foldStride]
    }
    return finishAxisSum(result)
}

@inline(never)
private func axisControl(layout: AxisLayout, buffers: AxisBuffers) -> Double {
    for row in 0 ..< layout.rows {
        for column in 0 ..< layout.columns {
            buffers.output[row * layout.columns + column] = axisControlValue(
                row: row, column: column, layout: layout, buffers: buffers
            )
        }
    }
    return buffers.checksum
}

@inline(never)
private func axisControl(layout: AxisLayout, buffers: AxisBuffers, tasks: Int) async -> Double {
    let count = layout.rows * layout.columns
    let chunks = min(count, tasks)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunks {
            let start = chunk * (count / chunks) + min(chunk, count % chunks)
            let end = start + count / chunks + (chunk < count % chunks ? 1 : 0)
            group.addTask {
                var row = start / layout.columns, column = start % layout.columns
                for offset in start ..< end {
                    buffers.output[offset] = axisControlValue(row: row, column: column, layout: layout, buffers: buffers)
                    column += 1
                    if column == layout.columns {
                        column = 0
                        row += 1
                    }
                }
            }
        }
    }
    return buffers.checksum
}

func makeAxisReductionBenchmarks(rows: Int, columns: Int, shape: Shape<3>, taskCount: Int) -> [Benchmark] {
    var benchmarks: [Benchmark] = []
    for rank in [2, 3] {
        let extents = rank == 2 ? [rows, columns] : [shape.extent[0], shape.extent[1], shape.extent[2]]
        let count = extents.reduce(1, *)
        for axis in 0 ..< rank {
            let layout = AxisLayout(extents: extents, axis: axis)
            let outputCount = layout.rows * layout.columns
            // Independent coordinate/linear-offset oracle; no use of the control's strides.
            let expected: [Double] = (0 ..< outputCount).map { offset in
                let remaining = extents.indices.filter { $0 != axis }
                var index = Array(repeating: 0, count: rank)
                var ordinal = offset
                for dimension in remaining.reversed() {
                    index[dimension] = ordinal % extents[dimension]
                    ordinal /= extents[dimension]
                }
                var sum = 3.0
                for coordinate in 0 ..< extents[axis] {
                    index[axis] = coordinate
                    var sourceOffset = 0
                    for dimension in 0 ..< rank {
                        sourceOffset = sourceOffset * extents[dimension] + index[dimension]
                    }
                    sum += axisInput(sourceOffset)
                }
                return finishAxisSum(sum)
            }
            for parallel in [false, true] {
                for library in [true, false] {
                    let buffers = AxisBuffers(inputCount: count, outputCount: outputCount)
                    benchmarks.append(Benchmark(
                        name: "axis reduce / \(rank)D axis \(axis) / \(parallel ? "Par" : "Seq") / \(library ? "lib" : "raw")",
                        elementCount: count, expected: expected[0] + expected[outputCount - 1],
                        validate: {
                            for offset in expected.indices {
                                precondition(buffers.output[offset] == expected[offset], "axis reduction mismatch at \(offset)")
                            }
                        }
                    ) {
                        if !library {
                            return parallel
                                ? await axisControl(layout: layout, buffers: buffers, tasks: taskCount)
                                : axisControl(layout: layout, buffers: buffers)
                        }
                        if rank == 2 {
                            return parallel
                                ? await axisLibrary2(rows: rows, columns: columns, axis: axis, buffers: buffers, tasks: taskCount)
                                : axisLibrary2(rows: rows, columns: columns, axis: axis, buffers: buffers)
                        }
                        return parallel
                            ? await axisLibrary3(shape: shape, axis: axis, buffers: buffers, tasks: taskCount)
                            : axisLibrary3(shape: shape, axis: axis, buffers: buffers)
                    })
                }
            }
        }
    }
    return benchmarks
}
