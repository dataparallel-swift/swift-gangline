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

@inline(__always)
private func coordinate2(_ row: Int, _ column: Int) -> Double {
    Double(row) * 0.5 + Double(column) * 1.25 + Double((row ^ column) & 31)
}

@inline(__always)
private func coordinate3(_ plane: Int, _ row: Int, _ column: Int) -> Double {
    coordinate2(row, column) + Double(plane) * 2.75 + Double((plane & 7) * (row & 15))
}

@inline(__always)
private func finishCoordinate(_ value: Double) -> Double {
    value * 1.5 + 2
}

/// Only benchmark runs write this buffer, and parallel runs own disjoint slots.
/// Every launched task joins before validation or destruction can access it.
private final class IndexOutput: @unchecked Sendable {
    let values: UnsafeMutableBufferPointer<Double>

    init(count: Int) {
        values = .allocate(capacity: count)
        values.initialize(repeating: .nan)
    }

    deinit {
        values.deinitialize()
        values.deallocate()
    }

    var checksum: Double {
        values[0] + values[values.count - 1]
    }

    func validate(_ expected: (Int) -> Double) {
        for offset in values.indices {
            precondition(values[offset] == expected(offset), "index benchmark mismatch at offset \(offset)")
        }
    }
}

@inline(__always)
private func source2(rows: Int, columns: Int) -> Pull<2, Never, Double> {
    Pull(shape: Shape(rows, columns)) { index in
        coordinate2(index[0], index[1])
    }
}

@inline(__always)
private func source3(shape: Shape<3>) -> Pull<3, Never, Double> {
    Pull(shape: shape) { index in
        coordinate3(index[0], index[1], index[2])
    }
}

@inline(never)
private func library2(rows: Int, columns: Int, routed: Bool, output: IndexOutput) -> Double {
    let source = source2(rows: rows, columns: columns)
    if routed {
        source.transposed(axes: [1, 0]).reversed(along: 0)
            .map(finishCoordinate).drain(into: output.values, using: .sequential())
    } else {
        source.map(finishCoordinate).drain(into: output.values, using: .sequential())
    }
    return output.checksum
}

@inline(never)
private func library2(rows: Int, columns: Int, routed: Bool, output: IndexOutput, tasks: Int) async -> Double {
    let source = source2(rows: rows, columns: columns)
    let context = MulticoreContext(maximumTaskCount: tasks)
    if routed {
        await source.transposed(axes: [1, 0]).reversed(along: 0)
            .map(finishCoordinate).drain(into: output.values, using: .parallel(), with: context)
    } else {
        await source.map(finishCoordinate).drain(into: output.values, using: .parallel(), with: context)
    }
    return output.checksum
}

@inline(never)
private func library3(shape: Shape<3>, routed: Bool, output: IndexOutput) -> Double {
    let source = source3(shape: shape)
    if routed {
        source.transposed(axes: [2, 0, 1]).reversed(along: 1)
            .map(finishCoordinate).drain(into: output.values, using: .sequential())
    } else {
        source.map(finishCoordinate).drain(into: output.values, using: .sequential())
    }
    return output.checksum
}

@inline(never)
private func library3(shape: Shape<3>, routed: Bool, output: IndexOutput, tasks: Int) async -> Double {
    let source = source3(shape: shape)
    let context = MulticoreContext(maximumTaskCount: tasks)
    if routed {
        await source.transposed(axes: [2, 0, 1]).reversed(along: 1)
            .map(finishCoordinate).drain(into: output.values, using: .parallel(), with: context)
    } else {
        await source.map(finishCoordinate).drain(into: output.values, using: .parallel(), with: context)
    }
    return output.checksum
}

@inline(__always)
private func serial2(rows: Int, columns: Int, output: IndexOutput, value: (Int, Int) -> Double) {
    for row in 0 ..< rows {
        for column in 0 ..< columns {
            output.values[row * columns + column] = value(row, column)
        }
    }
}

@inline(__always)
private func serial3(planes: Int, rows: Int, columns: Int, output: IndexOutput, value: (Int, Int, Int) -> Double) {
    for plane in 0 ..< planes {
        for row in 0 ..< rows {
            for column in 0 ..< columns {
                output.values[(plane * rows + row) * columns + column] = value(plane, row, column)
            }
        }
    }
}

@inline(never)
private func control2(rows: Int, columns: Int, routed: Bool, output: IndexOutput) -> Double {
    if routed {
        serial2(rows: columns, columns: rows, output: output) { row, column in
            finishCoordinate(coordinate2(column, columns - 1 - row))
        }
    } else {
        serial2(rows: rows, columns: columns, output: output) { row, column in
            finishCoordinate(coordinate2(row, column))
        }
    }
    return output.checksum
}

@inline(never)
private func control3(shape: Shape<3>, routed: Bool, output: IndexOutput) -> Double {
    let planes = shape.extent[0], rows = shape.extent[1], columns = shape.extent[2]
    if routed {
        serial3(planes: columns, rows: planes, columns: rows, output: output) { plane, row, column in
            finishCoordinate(coordinate3(planes - 1 - row, column, plane))
        }
    } else {
        serial3(planes: planes, rows: rows, columns: columns, output: output) { plane, row, column in
            finishCoordinate(coordinate3(plane, row, column))
        }
    }
    return output.checksum
}

@inline(__always)
private func parallel2(
    rows: Int, columns: Int, output: IndexOutput, tasks: Int,
    value: @Sendable @escaping (Int, Int) -> Double
) async {
    let count = rows * columns
    let chunks = min(count, tasks)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunks {
            let start = chunk * (count / chunks) + min(chunk, count % chunks)
            let end = start + count / chunks + (chunk < count % chunks ? 1 : 0)
            group.addTask {
                var row = start / columns, column = start % columns
                for offset in start ..< end {
                    output.values[offset] = value(row, column)
                    column += 1
                    if column == columns {
                        column = 0; row += 1
                    }
                }
            }
        }
    }
}

@inline(__always)
private func parallel3(
    planes: Int, rows: Int, columns: Int, output: IndexOutput, tasks: Int,
    value: @Sendable @escaping (Int, Int, Int) -> Double
) async {
    let count = planes * rows * columns
    let chunks = min(count, tasks)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunks {
            let start = chunk * (count / chunks) + min(chunk, count % chunks)
            let end = start + count / chunks + (chunk < count % chunks ? 1 : 0)
            group.addTask {
                var plane = start / (rows * columns)
                var row = (start / columns) % rows, column = start % columns
                for offset in start ..< end {
                    output.values[offset] = value(plane, row, column)
                    column += 1
                    if column == columns {
                        column = 0
                        row += 1
                        if row == rows {
                            row = 0; plane += 1
                        }
                    }
                }
            }
        }
    }
}

@inline(never)
private func control2(rows: Int, columns: Int, routed: Bool, output: IndexOutput, tasks: Int) async -> Double {
    if routed {
        await parallel2(rows: columns, columns: rows, output: output, tasks: tasks) { row, column in
            finishCoordinate(coordinate2(column, columns - 1 - row))
        }
    } else {
        await parallel2(rows: rows, columns: columns, output: output, tasks: tasks) { row, column in
            finishCoordinate(coordinate2(row, column))
        }
    }
    return output.checksum
}

@inline(never)
private func control3(shape: Shape<3>, routed: Bool, output: IndexOutput, tasks: Int) async -> Double {
    let planes = shape.extent[0], rows = shape.extent[1], columns = shape.extent[2]
    if routed {
        await parallel3(planes: columns, rows: planes, columns: rows, output: output, tasks: tasks) { plane, row, column in
            finishCoordinate(coordinate3(planes - 1 - row, column, plane))
        }
    } else {
        await parallel3(planes: planes, rows: rows, columns: columns, output: output, tasks: tasks) { plane, row, column in
            finishCoordinate(coordinate3(plane, row, column))
        }
    }
    return output.checksum
}

func makeIndexBenchmarks(rows: Int, columns: Int, shape: Shape<3>, taskCount: Int) -> [Benchmark] {
    var benchmarks: [Benchmark] = []
    for rank in [2, 3] {
        for routed in [false, true] {
            // Independent linear-offset oracle checks routing and every output slot.
            let expected: (Int) -> Double = { offset in
                if rank == 2 {
                    let row = offset / (routed ? rows : columns)
                    let column = offset % (routed ? rows : columns)
                    return finishCoordinate(routed
                        ? coordinate2(column, columns - 1 - row)
                        : coordinate2(row, column))
                }
                let a = shape.extent[0], b = shape.extent[1], c = shape.extent[2]
                let rowCount = routed ? a : b, columnCount = routed ? b : c
                let plane = offset / (rowCount * columnCount)
                let row = (offset / columnCount) % rowCount, column = offset % columnCount
                return finishCoordinate(routed
                    ? coordinate3(a - 1 - row, column, plane)
                    : coordinate3(plane, row, column))
            }
            let count = rank == 2 ? rows * columns : shape.size
            for parallel in [false, true] {
                for library in [true, false] {
                    let output = IndexOutput(count: count)
                    let name = "index / \(rank)D \(routed ? "route" : "coords") / \(parallel ? "Par" : "Seq") / \(library ? "lib" : "raw")"
                    benchmarks.append(Benchmark(
                        name: name, elementCount: count, expected: expected(0) + expected(count - 1),
                        validate: { output.validate(expected) }
                    ) {
                        if rank == 2 {
                            if parallel {
                                return library
                                    ? await library2(rows: rows, columns: columns, routed: routed, output: output, tasks: taskCount)
                                    : await control2(rows: rows, columns: columns, routed: routed, output: output, tasks: taskCount)
                            }
                            return library
                                ? library2(rows: rows, columns: columns, routed: routed, output: output)
                                : control2(rows: rows, columns: columns, routed: routed, output: output)
                        }
                        if parallel {
                            return library
                                ? await library3(shape: shape, routed: routed, output: output, tasks: taskCount)
                                : await control3(shape: shape, routed: routed, output: output, tasks: taskCount)
                        }
                        return library
                            ? library3(shape: shape, routed: routed, output: output)
                            : control3(shape: shape, routed: routed, output: output)
                    })
                }
            }
        }
    }
    return benchmarks
}
