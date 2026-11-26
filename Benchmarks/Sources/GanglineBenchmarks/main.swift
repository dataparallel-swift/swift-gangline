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

import Foundation
import Gangline
import GanglineBenchmarkFixtures
import GanglineMulticore
import GanglineSequential
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

private final class Buffer<Element>: @unchecked Sendable {
    let value: UnsafeMutableBufferPointer<Element>

    init(repeating element: Element, count: Int) {
        value = .allocate(capacity: count)
        value.initialize(repeating: element)
    }

    deinit {
        value.deinitialize()
        value.deallocate()
    }
}

private final class BufferReference<Element>: @unchecked Sendable {
    let value: UnsafeMutableBufferPointer<Element>

    init(_ value: UnsafeMutableBufferPointer<Element>) {
        self.value = value
    }
}

private final class BoxedDouble: @unchecked Sendable {
    let value: Double

    init(_ value: Double) {
        self.value = value
    }
}

private struct Configuration {
    let sampleCount: Int
    let rank1Count: Int
    let rank2Side: Int
    let rank3Shape: Shape<3>
    let taskGroupOverheadIterations: Int
    let taskGroupReductionSizes: [Int]

    var rank3Count: Int {
        rank3Shape.size
    }

    static let full = Configuration(
        sampleCount: 7,
        rank1Count: 1 << 20,
        rank2Side: 1 << 10,
        rank3Shape: Shape(128, 128, 64),
        taskGroupOverheadIterations: 1 << 10,
        taskGroupReductionSizes: [1 << 10, 1 << 12, 1 << 14, 1 << 16, 1 << 18]
    )

    static let smoke = Configuration(
        sampleCount: 1,
        rank1Count: 1 << 12,
        rank2Side: 1 << 6,
        rank3Shape: Shape(16, 16, 16),
        taskGroupOverheadIterations: 8,
        taskGroupReductionSizes: []
    )
}

struct Benchmark {
    let name: String
    let elementCount: Int
    let expected: Double
    let unitName: String
    let run: () async -> Double
    let validate: () -> Void

    init(
        name: String,
        elementCount: Int,
        expected: Double,
        unitName: String = "element",
        validate: @escaping () -> Void = {},
        run: @escaping () async -> Double
    ) {
        self.name = name
        self.elementCount = elementCount
        self.expected = expected
        self.unitName = unitName
        self.run = run
        self.validate = validate
    }
}

@inline(__always)
private func pointwiseValue(_ value: Double) -> Double {
    let doubled = value * 2
    let incremented = doubled + 1
    return incremented * incremented - 3
}

@inline(__always)
private func heavyValue(_ value: Double) -> Double {
    var result = value
    for _ in 0 ..< 16 {
        result = result * 1.000_000_119_209_289_6 + 0.5
    }
    return result
}

@inline(never)
private func runDirect(_ output: UnsafeMutableBufferPointer<Double>) -> Double {
    for offset in output.indices {
        output[offset] = pointwiseValue(Double(offset))
    }
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runVisibleOneMap(
    _ output: UnsafeMutableBufferPointer<Double>
) async -> Double {
    let source = Pull(shape: Shape(output.count)) { index in Double(index[0]) }
    source.map(pointwiseValue).drain(into: output, using: .sequential())
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runVisibleFourMaps<B: Backend>(
    _ output: UnsafeMutableBufferPointer<Double>,
    using backend: B
) async -> Double where B.BodyFailure == Never, B.Failure == Never {
    let source = Pull(shape: Shape(output.count)) { index in Double(index[0]) }
    let pipeline = source
        .map { $0 * 2 }
        .map { $0 + 1 }
        .map { $0 * $0 }
        .map { $0 - 3 }
    await pipeline.drain(into: output, using: backend)
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runVisibleFourMaps<B: SynchronousBackend>(
    _ output: UnsafeMutableBufferPointer<Double>,
    using backend: B
) -> Double where B.BodyFailure == Never, B.Failure == Never {
    let source = Pull(shape: Shape(output.count)) { index in Double(index[0]) }
    let pipeline = source
        .map { $0 * 2 }
        .map { $0 + 1 }
        .map { $0 * $0 }
        .map { $0 - 3 }
    pipeline.drain(into: output, using: backend)
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runConcreteSeqFourMaps(
    _ output: UnsafeMutableBufferPointer<Double>
) async -> Double {
    // This concrete implementation controls the adjacent specialisation benchmark.
    let source = Pull(shape: Shape(output.count)) { index in Double(index[0]) }
    let pipeline = source
        .map { $0 * 2 }
        .map { $0 + 1 }
        .map { $0 * $0 }
        .map { $0 - 3 }
    pipeline.drain(into: output, using: .sequential())
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runOpaqueFourMaps(
    _ output: UnsafeMutableBufferPointer<Double>
) async -> Double {
    makeOpaquePointwisePipeline(count: output.count)
        .drain(into: output, using: .sequential())
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runRankTwo(
    side: Int,
    _ output: UnsafeMutableBufferPointer<Double>
) async -> Double {
    let source = Pull(shape: Shape(side, side)) { index in
        Double(index[0] * side + index[1])
    }
    source.map(pointwiseValue).drain(into: output, using: .sequential())
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runRankThree(
    shape: Shape<3>,
    _ output: UnsafeMutableBufferPointer<Double>
) async -> Double {
    let source = Pull(shape: shape, produce: { index in
        Double((index[0] * shape.extent[1] + index[1]) * shape.extent[2] + index[2])
    })
    source.map(pointwiseValue).drain(into: output, using: .sequential())
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runReshape(
    side: Int,
    _ output: UnsafeMutableBufferPointer<Double>
) async -> Double {
    let source = Pull(shape: Shape(side, side)) { index in
        Double(index[0] * side + index[1])
    }
    source
        .reshape(to: Shape(output.count))
        .map(pointwiseValue)
        .drain(into: output, using: .sequential())
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runBitwiseArray(count: Int) async -> Double {
    let source = Pull(shape: Shape(count)) { index in
        pointwiseValue(Double(index[0]))
    }
    let array = Array(source, using: .sequential())
    return array[0] + array[array.count - 1]
}

@inline(never)
private func runNontrivialArray(count: Int) async -> Double {
    let source = Pull(shape: Shape(count)) { index in
        BoxedDouble(pointwiseValue(Double(index[0])))
    }
    let array = Array(source, using: .sequential())
    return array[0].value + array[array.count - 1].value
}

@inline(never)
private func runHeavy<B: Backend>(
    _ output: UnsafeMutableBufferPointer<Double>,
    using backend: B
) async -> Double where B.BodyFailure == Never, B.Failure == Never {
    let source = Pull(shape: Shape(output.count)) { index in
        heavyValue(Double(index[0]))
    }
    await source.drain(into: output, using: backend)
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runHeavy<B: SynchronousBackend>(
    _ output: UnsafeMutableBufferPointer<Double>,
    using backend: B
) -> Double where B.BodyFailure == Never, B.Failure == Never {
    let source = Pull(shape: Shape(output.count)) { index in
        heavyValue(Double(index[0]))
    }
    source.drain(into: output, using: backend)
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runDirectPar(
    _ output: UnsafeMutableBufferPointer<Double>,
    taskCount: Int
) async -> Double {
    let output = BufferReference(output)
    await Par<Never>.parallelFor(
        Shape(output.value.count),
        with: MulticoreContext(maximumTaskCount: taskCount)
    ) { index in
        output.value[index[0]] = pointwiseValue(Double(index[0]))
    }
    return output.value[0] + output.value[output.value.count - 1]
}

@inline(__always)
private func runTaskGroupChunks(
    count: Int,
    taskCount: Int,
    _ body: @Sendable @escaping (Int, Range<Int>) -> Void
) async {
    let chunkCount = min(count, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: count)
            group.addTask {
                body(chunk, bounds)
            }
        }
    }
}

@inline(never)
private func runDirectTaskGroup(
    _ output: UnsafeMutableBufferPointer<Double>,
    taskCount: Int
) async -> Double {
    let output = BufferReference(output)
    let chunkCount = min(output.value.count, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(
                chunk: chunk,
                chunkCount: chunkCount,
                elementCount: output.value.count
            )
            group.addTask {
                for offset in bounds {
                    output.value[offset] = pointwiseValue(Double(offset))
                }
            }
        }
    }
    return output.value[0] + output.value[output.value.count - 1]
}

@inline(never)
private func runDirectReduction(count: Int) -> Double {
    var result = 0.0
    for offset in 0 ..< count {
        result += Double(offset + 1)
    }
    return result
}

@inline(never)
private func runDirectBufferReduction(_ input: Buffer<Double>) -> Double {
    var result = 0.0
    for value in input.value {
        result += value
    }
    return result
}

@inline(never)
private func runDirectPullBufferReduction(_ input: Buffer<Double>) -> Double {
    let shape = Shape(input.value.count)
    let source = Pull(shape: shape, from: UnsafeBufferPointer(input.value))
    var result = 0.0
    for offset in 0 ..< shape.size {
        result += source.produce(at: Index([offset]))
    }
    return result
}

@inline(never)
private func runTreeReduction<B: Backend>(
    count: Int,
    scratch: UnsafeMutableBufferPointer<Double>,
    output: UnsafeMutableBufferPointer<Double>,
    using backend: B
) async -> Double where B.BodyFailure == Never, B.Failure == Never {
    let source = Pull(shape: Shape(count)) { index in
        Double(index[0] + 1)
    }
    let scratchShape = Shape(scratch.count)
    let scratchView = MutableStorageView(
        source: Pull(shape: scratchShape, from: UnsafeBufferPointer(scratch)),
        sink: Push(shape: scratchShape, into: scratch)
    )
    let outputSink = Push<0, Never, Double>(shape: Shape(), into: output)

    await source.reduceAll(
        0, +,
        into: outputSink,
        scratch: scratchView,
        strategy: .tree,
        using: backend
    )
    return output[0]
}

@inline(never)
private func runSerialChunkReduction(
    _ input: Buffer<Double>, partials: Buffer<Double>, output: Buffer<Double>, chunks: Int
) -> Double {
    let source = Pull(from: UnsafeBufferPointer(input.value))
    let scratch = MutableStorageView(
        source: Pull(from: UnsafeBufferPointer(partials.value)), sink: Push(into: partials.value)
    )
    source.reduceAll(
        0, +,
        into: Push<0, Never, Double>(shape: Shape(), into: output.value),
        scratch: scratch,
        strategy: .chunked(chunkCount: chunks),
        using: .sequential()
    )
    return output.value[0]
}

@inline(never)
private func runSerialChunkControl(_ input: Buffer<Double>, partials: Buffer<Double>, chunks: Int) -> Double {
    let count = input.value.count
    let chunkCount = min(count, chunks)
    for chunk in 0 ..< chunkCount {
        let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: count)
        var partial = input.value[bounds.lowerBound]
        for offset in bounds.lowerBound + 1 ..< bounds.upperBound {
            partial += input.value[offset]
        }
        partials.value[chunk] = partial
    }
    var result = 0.0
    for chunk in 0 ..< chunkCount {
        result += partials.value[chunk]
    }
    return result
}

@inline(never)
private func runSerialTreeReduction(
    _ input: Buffer<Double>, scratch: Buffer<Double>, output: Buffer<Double>
) -> Double {
    let storage = MutableStorageView(
        source: Pull(from: UnsafeBufferPointer(scratch.value)), sink: Push(into: scratch.value)
    )
    Pull(from: UnsafeBufferPointer(input.value)).reduceAll(
        0, +,
        into: Push<0, Never, Double>(shape: Shape(), into: output.value),
        scratch: storage,
        strategy: .tree,
        using: .sequential()
    )
    return output.value[0]
}

@inline(never)
private func runSerialTreeControl(_ input: Buffer<Double>, scratch: Buffer<Double>) -> Double {
    let count = input.value.count
    guard count > 1 else { return count == 0 ? 0 : 0 + input.value[0] }
    var currentCount = count / 2 + count % 2
    for index in 0 ..< currentCount {
        let first = index * 2
        scratch.value[index] = first + 1 < count ? input.value[first] + input.value[first + 1] : input.value[first]
    }
    var inputOffset = 0
    var outputOffset = currentCount
    while currentCount > 1 {
        let nextCount = currentCount / 2 + currentCount % 2
        for index in 0 ..< nextCount {
            let first = index * 2
            scratch.value[outputOffset + index] = first + 1 < currentCount
                ? scratch.value[inputOffset + first] + scratch.value[inputOffset + first + 1]
                : scratch.value[inputOffset + first]
        }
        inputOffset = outputOffset
        outputOffset += nextCount
        currentCount = nextCount
    }
    return 0 + scratch.value[inputOffset]
}

@inline(never)
private func runSerialShapedReduction<let Rank: Int>(
    _ shape: Shape<Rank>,
    input: Buffer<Double>,
    scratch: Buffer<Double>,
    output: Buffer<Double>,
    strategy: ReduceAllStrategy
) -> Double {
    let storage = MutableStorageView(
        source: Pull(from: UnsafeBufferPointer(scratch.value)), sink: Push(into: scratch.value)
    )
    Pull(shape: shape, from: UnsafeBufferPointer(input.value)).reduceAll(
        0, +,
        into: Push(shape: Shape(), into: output.value),
        scratch: storage,
        strategy: strategy,
        using: .sequential()
    )
    return output.value[0]
}

private func makeShapedReductionBenchmarks<let Rank: Int>(
    _ shape: Shape<Rank>,
    chunks: Int
) -> [Benchmark] {
    let input = Buffer(repeating: 0.0, count: shape.size)
    for offset in input.value.indices {
        input.value[offset] = Double(offset % 19)
    }
    let expected = input.value.reduce(0, +)
    let output = Buffer(repeating: 0.0, count: 1)
    let variants: [(String, ReduceAllStrategy)] = [("chunks", .chunked(chunkCount: chunks)), ("tree", .tree)]
    return variants.flatMap { name, strategy in
        let scratch = Buffer(repeating: 0.0, count: strategy.scratchCount(for: shape.size))
        let prefix = "reduction shaped / \(Rank)D / \(name)"
        return [
            Benchmark(name: "\(prefix) / library", elementCount: shape.size, expected: expected) {
                runSerialShapedReduction(shape, input: input, scratch: scratch, output: output, strategy: strategy)
            },
            Benchmark(name: "\(prefix) / control", elementCount: shape.size, expected: expected) {
                strategy == .tree
                    ? runSerialTreeControl(input, scratch: scratch)
                    : runSerialChunkControl(input, partials: scratch, chunks: chunks)
            },
        ]
    }
}

@inline(never)
private func runTreeReduction<B: SynchronousBackend>(
    count: Int,
    scratch: UnsafeMutableBufferPointer<Double>,
    output: UnsafeMutableBufferPointer<Double>,
    using backend: B
) -> Double where B.BodyFailure == Never, B.Failure == Never {
    let source = Pull(shape: Shape(count)) { index in
        Double(index[0] + 1)
    }
    let scratchShape = Shape(scratch.count)
    let scratchView = MutableStorageView(
        source: Pull(shape: scratchShape, from: UnsafeBufferPointer(scratch)),
        sink: Push(shape: scratchShape, into: scratch)
    )
    let outputSink = Push<0, Never, Double>(shape: Shape(), into: output)

    source.reduceAll(
        0, +,
        into: outputSink,
        scratch: scratchView,
        strategy: .tree,
        using: backend
    )
    return output[0]
}

@inline(never)
private func runAllocatedTreeReduction<B: Backend>(
    count: Int,
    using backend: B
) async -> Double where B.BodyFailure == Never, B.Failure == Never {
    let scratch = Buffer(
        repeating: 0.0,
        count: ReduceAllStrategy.tree.scratchCount(for: count)
    )
    let output = Buffer(repeating: 0.0, count: 1)
    return await runTreeReduction(
        count: count,
        scratch: scratch.value,
        output: output.value,
        using: backend
    )
}

@inline(never)
private func runChunkReduction<B: Backend>(
    _ input: Buffer<Double>,
    chunkCount: Int,
    partials: Buffer<Double>,
    output: Buffer<Double>,
    using backend: B,
    with context: B.Context
) async -> Double where B.BodyFailure == Never, B.Failure == Never {
    let source = Pull(shape: Shape(input.value.count), from: UnsafeBufferPointer(input.value))
    let shape = Shape(partials.value.count)
    let scratch = MutableStorageView(
        source: Pull(shape: shape, from: UnsafeBufferPointer(partials.value)),
        sink: Push(shape: shape, into: partials.value)
    )
    await source.reduceAll(
        0, +,
        into: Push<0, Never, Double>(shape: Shape(), into: output.value),
        scratch: scratch,
        strategy: .chunked(chunkCount: chunkCount),
        using: backend,
        with: context
    )
    return output.value[0]
}

@inline(never)
private func runAllocatedTreeReduction<B: SynchronousBackend>(
    count: Int,
    using backend: B
) -> Double where B.BodyFailure == Never, B.Failure == Never {
    let scratch = Buffer(
        repeating: 0.0,
        count: ReduceAllStrategy.tree.scratchCount(for: count)
    )
    let output = Buffer(repeating: 0.0, count: 1)
    return runTreeReduction(
        count: count,
        scratch: scratch.value,
        output: output.value,
        using: backend
    )
}

@inline(never)
private func runEmptyTaskGroups(
    taskCount: Int,
    iterationCount: Int
) async -> Double {
    for _ in 0 ..< iterationCount {
        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< taskCount {
                group.addTask {}
            }
        }
    }
    return Double(taskCount * iterationCount)
}

@inline(__always)
private func chunkBounds(
    chunk: Int,
    chunkCount: Int,
    elementCount: Int
) -> Range<Int> {
    let chunkSize = elementCount / chunkCount
    let largerChunkCount = elementCount % chunkCount
    let start = chunk * chunkSize + min(chunk, largerChunkCount)
    let count = chunkSize + (chunk < largerChunkCount ? 1 : 0)
    return start ..< start + count
}

@inline(never)
private func runTaskGroupRangeReduction(
    count: Int,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let chunkCount = min(count, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: count)
            group.addTask {
                var partial = 0.0
                for offset in bounds {
                    partial += Double(offset + 1)
                }
                partials.value[chunk] = partial
            }
        }
    }

    var result = 0.0
    for chunk in 0 ..< chunkCount {
        result += partials.value[chunk]
    }
    return result
}

@inline(never)
private func runAllocatedTaskGroupRangeReduction(
    count: Int,
    taskCount: Int
) async -> Double {
    let partials = Buffer(repeating: 0.0, count: min(count, taskCount))
    return await runTaskGroupRangeReduction(
        count: count,
        taskCount: taskCount,
        partials: partials
    )
}

@inline(never)
private func runTaskGroupReturningReduction(
    count: Int,
    taskCount: Int
) async -> Double {
    let chunkCount = min(count, taskCount)
    return await withTaskGroup(of: Double.self, returning: Double.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: count)
            group.addTask {
                var partial = 0.0
                for offset in bounds {
                    partial += Double(offset + 1)
                }
                return partial
            }
        }

        var result = 0.0
        for await partial in group {
            result += partial
        }
        return result
    }
}

@inline(never)
private func runTaskGroupPullReduction(
    count: Int,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let source = Pull(shape: Shape(count)) { index in
        Double(index[0] + 1)
    }
    let chunkCount = min(count, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: count)
            group.addTask {
                var partial = 0.0
                for offset in bounds {
                    partial += source.produce(at: Index([offset]))
                }
                partials.value[chunk] = partial
            }
        }
    }

    var result = 0.0
    for chunk in 0 ..< chunkCount {
        result += partials.value[chunk]
    }
    return result
}

@inline(never)
private func runTaskGroupBufferReduction(
    _ input: Buffer<Double>,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let count = input.value.count
    let chunkCount = min(count, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: count)
            group.addTask {
                var partial = 0.0
                for offset in bounds {
                    partial += input.value[offset]
                }
                partials.value[chunk] = partial
            }
        }
    }

    var result = 0.0
    for chunk in 0 ..< chunkCount {
        result += partials.value[chunk]
    }
    return result
}

@inline(never)
private func runTaskGroupElementClosureReduction(
    _ input: Buffer<Double>,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let produce: @Sendable (Int) -> Double = { offset in
        input.value[offset]
    }
    let count = input.value.count
    let chunkCount = min(count, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: count)
            group.addTask {
                var partial = 0.0
                for offset in bounds {
                    partial += produce(offset)
                }
                partials.value[chunk] = partial
            }
        }
    }

    var result = 0.0
    for chunk in 0 ..< chunkCount {
        result += partials.value[chunk]
    }
    return result
}

@inline(never)
private func runTaskGroupIndexClosureReduction(
    _ input: Buffer<Double>,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let shape = Shape(input.value.count)
    let produce: @Sendable (Index<1>) -> Double = { index in
        input.value[shape.linearize(index)]
    }
    let chunkCount = min(shape.size, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: shape.size)
            group.addTask {
                var partial = 0.0
                for offset in bounds {
                    partial += produce(Index(offset))
                }
                partials.value[chunk] = partial
            }
        }
    }

    var result = 0.0
    for chunk in 0 ..< chunkCount {
        result += partials.value[chunk]
    }
    return result
}

@inline(never)
private func runTaskGroupFlattenedPipelineReduction(
    count: Int,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let source: @Sendable (Index<1>) -> Double = { index in
        Double(index[0] + 1)
    }
    let doubled: @Sendable (Index<1>) -> Double = { index in
        source(index) * 2
    }
    let incremented: @Sendable (Index<1>) -> Double = { index in
        doubled(index) + 1
    }
    let decremented: @Sendable (Index<1>) -> Double = { index in
        incremented(index) - 1
    }
    let result: @Sendable (Index<1>) -> Double = { index in
        decremented(index) * 0.5
    }
    let chunkCount = min(count, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: count)
            group.addTask {
                var partial = 0.0
                for offset in bounds {
                    partial += result(Index(offset))
                }
                partials.value[chunk] = partial
            }
        }
    }

    var total = 0.0
    for chunk in 0 ..< chunkCount {
        total += partials.value[chunk]
    }
    return total
}

@inline(never)
private func runTaskGroupMappedPullReduction(
    count: Int,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let source = Pull(shape: Shape(count)) { index in
        Double(index[0] + 1)
    }
    let doubled = source.map { $0 * 2 }
    let incremented = doubled.map { $0 + 1 }
    let decremented = incremented.map { $0 - 1 }
    let pipeline = decremented.map { $0 * 0.5 }
    let chunkCount = min(count, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: count)
            group.addTask {
                var partial = 0.0
                for offset in bounds {
                    partial += pipeline.produce(at: Index([offset]))
                }
                partials.value[chunk] = partial
            }
        }
    }

    var total = 0.0
    for chunk in 0 ..< chunkCount {
        total += partials.value[chunk]
    }
    return total
}

@inline(never)
private func runChunkedMappedPullReduction(
    count: Int,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let source = Pull(shape: Shape(count)) { index in
        Double(index[0] + 1)
    }
    let doubled = source.map { $0 * 2 }
    let incremented = doubled.map { $0 + 1 }
    let decremented = incremented.map { $0 - 1 }
    let pipeline = decremented.map { $0 * 0.5 }

    await runTaskGroupChunks(count: count, taskCount: taskCount) { chunk, bounds in
        var partial = 0.0
        for offset in bounds {
            partial += pipeline.produce(at: Index([offset]))
        }
        partials.value[chunk] = partial
    }

    var total = 0.0
    for chunk in 0 ..< min(count, taskCount) {
        total += partials.value[chunk]
    }
    return total
}

@inline(never)
private func runTaskGroupPullMethodReduction(
    _ input: Buffer<Double>,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let shape = Shape(input.value.count)
    let source = Pull(shape: shape, from: UnsafeBufferPointer(input.value))
    let produce: @Sendable (Index<1>) -> Double = source.produce(at:)
    let chunkCount = min(shape.size, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: shape.size)
            group.addTask {
                var partial = 0.0
                for offset in bounds {
                    partial += produce(Index(offset))
                }
                partials.value[chunk] = partial
            }
        }
    }

    var result = 0.0
    for chunk in 0 ..< chunkCount {
        result += partials.value[chunk]
    }
    return result
}

@inline(never)
private func runTaskGroupTaskLocalPullBufferReduction(
    _ input: Buffer<Double>,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let count = input.value.count
    let chunkCount = min(count, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: count)
            group.addTask {
                let source = Pull(
                    shape: Shape(count),
                    from: UnsafeBufferPointer(input.value)
                )
                var partial = 0.0
                for offset in bounds {
                    partial += source.produce(at: Index([offset]))
                }
                partials.value[chunk] = partial
            }
        }
    }

    var result = 0.0
    for chunk in 0 ..< chunkCount {
        result += partials.value[chunk]
    }
    return result
}

@inline(never)
private func runTaskGroupBulkClosureReduction(
    _ input: Buffer<Double>,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let reduce: @Sendable (Range<Int>) -> Double = { bounds in
        var partial = 0.0
        for offset in bounds {
            partial += input.value[offset]
        }
        return partial
    }
    let count = input.value.count
    let chunkCount = min(count, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: count)
            group.addTask {
                partials.value[chunk] = reduce(bounds)
            }
        }
    }

    var result = 0.0
    for chunk in 0 ..< chunkCount {
        result += partials.value[chunk]
    }
    return result
}

@inline(never)
private func runTaskGroupPullBufferReduction(
    _ input: Buffer<Double>,
    taskCount: Int,
    partials: Buffer<Double>
) async -> Double {
    let shape = Shape(input.value.count)
    let source = Pull(shape: shape, from: UnsafeBufferPointer(input.value))
    let chunkCount = min(shape.size, taskCount)
    await withTaskGroup(of: Void.self) { group in
        for chunk in 0 ..< chunkCount {
            let bounds = chunkBounds(chunk: chunk, chunkCount: chunkCount, elementCount: shape.size)
            group.addTask {
                var partial = 0.0
                for offset in bounds {
                    partial += source.produce(at: Index([offset]))
                }
                partials.value[chunk] = partial
            }
        }
    }

    var result = 0.0
    for chunk in 0 ..< chunkCount {
        result += partials.value[chunk]
    }
    return result
}

private func seconds(_ duration: Duration) -> Double {
    let components = duration.components
    return Double(components.seconds) + Double(components.attoseconds) / 1e18
}

private func makeBenchmarks(configuration: Configuration) -> [Benchmark] {
    let count = configuration.rank1Count
    let processorCount = max(1, ProcessInfo.processInfo.activeProcessorCount)
    let halfProcessorCount = max(1, processorCount / 2)
    let twiceProcessorCount = processorCount > Int.max / 2 ? Int.max : processorCount * 2
    let eightTimesProcessorCount = processorCount > Int.max / 8 ? Int.max : processorCount * 8
    let taskCounts = Array(Set([
        1,
        halfProcessorCount,
        processorCount,
        twiceProcessorCount,
        eightTimesProcessorCount,
    ])).sorted()
    let expectedPointwise = pointwiseValue(0) + pointwiseValue(Double(count - 1))
    let expectedHeavy = heavyValue(0) + heavyValue(Double(count - 1))
    let directOutput = Buffer(repeating: 0.0, count: count)
    let visibleOneOutput = Buffer(repeating: 0.0, count: count)
    let concreteSeqOutput = Buffer(repeating: 0.0, count: count)
    let genericSeqOutput = Buffer(repeating: 0.0, count: count)
    let opaqueOutput = Buffer(repeating: 0.0, count: count)
    let parallelOutput = Buffer(repeating: 0.0, count: count)
    let rankTwoOutput = Buffer(repeating: 0.0, count: count)
    let rankThreeOutput = Buffer(repeating: 0.0, count: configuration.rank3Count)
    let reshapeOutput = Buffer(repeating: 0.0, count: count)
    let heavySequentialOutput = Buffer(repeating: 0.0, count: count)
    let heavyParallelOutput = Buffer(repeating: 0.0, count: count)
    let reductionScratchCount = ReduceAllStrategy.tree.scratchCount(for: count)
    let reductionSequentialScratch = Buffer(repeating: 0.0, count: reductionScratchCount)
    let reductionSequentialOutput = Buffer(repeating: 0.0, count: 1)
    let reductionParallelScratch = Buffer(repeating: 0.0, count: reductionScratchCount)
    let reductionParallelOutput = Buffer(repeating: 0.0, count: 1)
    let taskGroupPartials = Buffer(repeating: 0.0, count: min(count, eightTimesProcessorCount))
    let chunkReductionOutput = Buffer(repeating: 0.0, count: 1)
    let reductionInput = Buffer(repeating: 0.0, count: count)
    for offset in reductionInput.value.indices {
        reductionInput.value[offset] = Double(offset + 1)
    }
    let nontrivialCount = max(2, count / 16)
    let expectedNontrivial = pointwiseValue(0) + pointwiseValue(Double(nontrivialCount - 1))
    let expectedReduction = Double(count) * Double(count + 1) / 2

    var benchmarks = [
        Benchmark(name: "reduction serial / chunks / library", elementCount: count, expected: expectedReduction) {
            runSerialChunkReduction(reductionInput, partials: taskGroupPartials, output: chunkReductionOutput, chunks: processorCount)
        },
        Benchmark(name: "reduction serial / chunks / control", elementCount: count, expected: expectedReduction) {
            runSerialChunkControl(reductionInput, partials: taskGroupPartials, chunks: processorCount)
        },
        Benchmark(name: "reduction serial / tree / library", elementCount: count, expected: expectedReduction) {
            runSerialTreeReduction(reductionInput, scratch: reductionSequentialScratch, output: reductionSequentialOutput)
        },
        Benchmark(name: "reduction serial / tree / control", elementCount: count, expected: expectedReduction) {
            runSerialTreeControl(reductionInput, scratch: reductionSequentialScratch)
        },
        Benchmark(name: "direct loop / rank 1", elementCount: count, expected: expectedPointwise) {
            runDirect(directOutput.value)
        },
        Benchmark(name: "visible / 1 map / Seq", elementCount: count, expected: expectedPointwise) {
            await runVisibleOneMap(visibleOneOutput.value)
        },
        Benchmark(name: "concrete / 4 maps / Seq", elementCount: count, expected: expectedPointwise) {
            await runConcreteSeqFourMaps(concreteSeqOutput.value)
        },
        Benchmark(name: "generic / 4 maps / Seq", elementCount: count, expected: expectedPointwise) {
            runVisibleFourMaps(genericSeqOutput.value, using: .sequential())
        },
        Benchmark(name: "opaque / 4 maps / Seq", elementCount: count, expected: expectedPointwise) {
            await runOpaqueFourMaps(opaqueOutput.value)
        },
        Benchmark(name: "generic / 4 maps / Par", elementCount: count, expected: expectedPointwise) {
            await runVisibleFourMaps(parallelOutput.value, using: .parallel())
        },
        Benchmark(name: "direct body / Par", elementCount: count, expected: expectedPointwise) {
            await runDirectPar(parallelOutput.value, taskCount: processorCount)
        },
        Benchmark(name: "direct body / task group", elementCount: count, expected: expectedPointwise) {
            await runDirectTaskGroup(parallelOutput.value, taskCount: processorCount)
        },
        Benchmark(name: "visible / rank 2 / Seq", elementCount: count, expected: expectedPointwise) {
            await runRankTwo(side: configuration.rank2Side, rankTwoOutput.value)
        },
        Benchmark(
            name: "visible / rank 3 / Seq",
            elementCount: configuration.rank3Count,
            expected: pointwiseValue(0) + pointwiseValue(Double(configuration.rank3Count - 1))
        ) {
            await runRankThree(shape: configuration.rank3Shape, rankThreeOutput.value)
        },
        Benchmark(name: "reshape rank 2 to 1 / Seq", elementCount: count, expected: expectedPointwise) {
            await runReshape(side: configuration.rank2Side, reshapeOutput.value)
        },
        Benchmark(name: "Array<Double> materialization", elementCount: count, expected: expectedPointwise) {
            await runBitwiseArray(count: count)
        },
        Benchmark(
            name: "Array<class> materialization",
            elementCount: nontrivialCount,
            expected: expectedNontrivial
        ) {
            await runNontrivialArray(count: nontrivialCount)
        },
        Benchmark(name: "heavier body / Seq", elementCount: count, expected: expectedHeavy) {
            runHeavy(heavySequentialOutput.value, using: .sequential())
        },
        Benchmark(name: "heavier body / Par", elementCount: count, expected: expectedHeavy) {
            await runHeavy(heavyParallelOutput.value, using: .parallel())
        },
        Benchmark(name: "reduction / direct loop", elementCount: count, expected: expectedReduction) {
            runDirectReduction(count: count)
        },
        Benchmark(name: "reduction / direct buffer", elementCount: count, expected: expectedReduction) {
            runDirectBufferReduction(reductionInput)
        },
        Benchmark(name: "reduction / direct Pull buffer", elementCount: count, expected: expectedReduction) {
            runDirectPullBufferReduction(reductionInput)
        },
        Benchmark(name: "reduction / Seq / allocated", elementCount: count, expected: expectedReduction) {
            runAllocatedTreeReduction(count: count, using: .sequential())
        },
        Benchmark(name: "reduction / Seq / reused", elementCount: count, expected: expectedReduction) {
            runTreeReduction(
                count: count,
                scratch: reductionSequentialScratch.value,
                output: reductionSequentialOutput.value,
                using: .sequential()
            )
        },
        Benchmark(name: "reduction / Par / allocated", elementCount: count, expected: expectedReduction) {
            await runAllocatedTreeReduction(count: count, using: .parallel())
        },
        Benchmark(name: "reduction / Par / reused", elementCount: count, expected: expectedReduction) {
            await runTreeReduction(
                count: count,
                scratch: reductionParallelScratch.value,
                output: reductionParallelOutput.value,
                using: .parallel()
            )
        },
    ]

    benchmarks.append(
        Benchmark(
            name: "task group / empty / \(processorCount) tasks",
            elementCount: configuration.taskGroupOverheadIterations,
            expected: Double(processorCount * configuration.taskGroupOverheadIterations),
            unitName: "group"
        ) {
            await runEmptyTaskGroups(
                taskCount: processorCount,
                iterationCount: configuration.taskGroupOverheadIterations
            )
        }
    )

    for taskCount in taskCounts {
        benchmarks.append(
            Benchmark(
                name: "reduction chunks / library buffer / \(taskCount) tasks",
                elementCount: count,
                expected: expectedReduction
            ) {
                await runChunkReduction(
                    reductionInput, chunkCount: taskCount,
                    partials: taskGroupPartials, output: chunkReductionOutput,
                    using: .parallel(), with: MulticoreContext(maximumTaskCount: taskCount)
                )
            }
        )
        benchmarks.append(
            Benchmark(
                name: "reduction chunks / hand-written buffer / \(taskCount) tasks",
                elementCount: count,
                expected: expectedReduction
            ) {
                await runTaskGroupBufferReduction(
                    reductionInput, taskCount: taskCount, partials: taskGroupPartials
                )
            }
        )
        benchmarks.append(
            Benchmark(
                name: "reduction chunks / hand-written Pull / \(taskCount) tasks",
                elementCount: count,
                expected: expectedReduction
            ) {
                await runTaskGroupPullBufferReduction(
                    reductionInput, taskCount: taskCount, partials: taskGroupPartials
                )
            }
        )
        benchmarks.append(
            Benchmark(
                name: "reduction / task group / \(taskCount) tasks",
                elementCount: count,
                expected: expectedReduction
            ) {
                await runTaskGroupRangeReduction(
                    count: count,
                    taskCount: taskCount,
                    partials: taskGroupPartials
                )
            }
        )
    }

    benchmarks.append(contentsOf: [
        Benchmark(
            name: "reduction / task group / allocated",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runAllocatedTaskGroupRangeReduction(
                count: count,
                taskCount: processorCount
            )
        },
        Benchmark(
            name: "reduction / task returns / \(processorCount) tasks",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runTaskGroupReturningReduction(
                count: count,
                taskCount: processorCount
            )
        },
        Benchmark(
            name: "reduction / task group Pull iota / \(processorCount) tasks",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runTaskGroupPullReduction(
                count: count,
                taskCount: processorCount,
                partials: taskGroupPartials
            )
        },
        Benchmark(
            name: "reduction / task group buffer / \(processorCount) tasks",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runTaskGroupBufferReduction(
                reductionInput,
                taskCount: processorCount,
                partials: taskGroupPartials
            )
        },
        Benchmark(
            name: "reduction / task group element closure",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runTaskGroupElementClosureReduction(
                reductionInput,
                taskCount: processorCount,
                partials: taskGroupPartials
            )
        },
        Benchmark(
            name: "reduction / task group index closure",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runTaskGroupIndexClosureReduction(
                reductionInput,
                taskCount: processorCount,
                partials: taskGroupPartials
            )
        },
        Benchmark(
            name: "reduction / flattened closure pipeline",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runTaskGroupFlattenedPipelineReduction(
                count: count,
                taskCount: processorCount,
                partials: taskGroupPartials
            )
        },
        Benchmark(
            name: "reduction / mapped Pull / direct tasks",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runTaskGroupMappedPullReduction(
                count: count,
                taskCount: processorCount,
                partials: taskGroupPartials
            )
        },
        Benchmark(
            name: "reduction / mapped Pull / chunk body",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runChunkedMappedPullReduction(
                count: count,
                taskCount: processorCount,
                partials: taskGroupPartials
            )
        },
        Benchmark(
            name: "reduction / task group Pull method",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runTaskGroupPullMethodReduction(
                reductionInput,
                taskCount: processorCount,
                partials: taskGroupPartials
            )
        },
        Benchmark(
            name: "reduction / task-local Pull buffer",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runTaskGroupTaskLocalPullBufferReduction(
                reductionInput,
                taskCount: processorCount,
                partials: taskGroupPartials
            )
        },
        Benchmark(
            name: "reduction / task group bulk closure",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runTaskGroupBulkClosureReduction(
                reductionInput,
                taskCount: processorCount,
                partials: taskGroupPartials
            )
        },
        Benchmark(
            name: "reduction / task group Pull buffer / \(processorCount) tasks",
            elementCount: count,
            expected: expectedReduction
        ) {
            await runTaskGroupPullBufferReduction(
                reductionInput,
                taskCount: processorCount,
                partials: taskGroupPartials
            )
        },
    ])

    for size in configuration.taskGroupReductionSizes {
        let expected = Double(size) * Double(size + 1) / 2
        benchmarks.append(contentsOf: [
            Benchmark(
                name: "reduction crossover / direct / \(size)",
                elementCount: size,
                expected: expected
            ) {
                runDirectReduction(count: size)
            },
            Benchmark(
                name: "reduction crossover / task group / \(size)",
                elementCount: size,
                expected: expected
            ) {
                await runTaskGroupRangeReduction(
                    count: size,
                    taskCount: processorCount,
                    partials: taskGroupPartials
                )
            },
        ])
    }

    let rectangle = Shape(configuration.rank2Side - 3, configuration.rank2Side + 5)
    let volume = Shape(
        configuration.rank3Shape.extent[0] - 3,
        configuration.rank3Shape.extent[1] + 5,
        configuration.rank3Shape.extent[2] + 1
    )
    benchmarks.append(contentsOf: makeIndexBenchmarks(
        rows: rectangle.extent[0],
        columns: rectangle.extent[1],
        shape: volume,
        taskCount: processorCount
    ))
    benchmarks.append(contentsOf: makeAxisReductionBenchmarks(
        rows: rectangle.extent[0],
        columns: rectangle.extent[1],
        shape: volume,
        taskCount: processorCount
    ))
    benchmarks.append(contentsOf: makeSegmentedReductionBenchmarks(count: configuration.rank1Count, taskCount: processorCount))
    benchmarks.append(contentsOf: makeSegmentedExpansionBenchmarks(count: configuration.rank1Count, taskCount: processorCount))
    benchmarks.append(contentsOf: makeShapedReductionBenchmarks(rectangle, chunks: processorCount))
    benchmarks.append(contentsOf: makeShapedReductionBenchmarks(volume, chunks: processorCount))
    return benchmarks
}

private func run(_ benchmark: Benchmark, sampleCount: Int) async {
    let warmupResult = await benchmark.run()
    precondition(warmupResult == benchmark.expected, "\(benchmark.name) produced an incorrect result")
    benchmark.validate()

    let clock = ContinuousClock()
    var samples: [Double] = []
    samples.reserveCapacity(sampleCount)

    for _ in 0 ..< sampleCount {
        let start = clock.now
        let result = await benchmark.run()
        let elapsed = start.duration(to: clock.now)
        precondition(result == benchmark.expected, "\(benchmark.name) produced an incorrect result")
        samples.append(seconds(elapsed) * 1e9 / Double(benchmark.elementCount))
    }

    samples.sort()
    benchmark.validate()
    let median = samples[samples.count / 2]
    let label = benchmark.name.padding(toLength: 46, withPad: " ", startingAt: 0)
    print("\(label) \(String(format: "%10.3f", median)) ns/\(benchmark.unitName)")
}

private struct Options {
    var filter: String?
    var list = false
    var sampleCount: Int?
    var smoke = false
}

private let usage = """
Usage: GanglineBenchmarks [options]

Options:
  --smoke                Use small correctness-oriented workloads.
  --filter <substring>   Run or list benchmarks whose names contain substring.
  --samples <count>      Override the number of timed samples per benchmark.
  --list                 List selected benchmark names without running them.
  -h, --help             Show this help.
"""

private func exitWithError(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n\n\(usage)\n".utf8))
    exit(EXIT_FAILURE)
}

private func parseOptions(_ arguments: ArraySlice<String>) -> Options {
    var arguments = arguments.makeIterator()
    var options = Options()

    while let argument = arguments.next() {
        switch argument {
        case "--smoke":
            options.smoke = true
        case "--filter":
            guard let filter = arguments.next(), !filter.isEmpty else {
                exitWithError("--filter requires a nonempty substring")
            }
            options.filter = filter
        case "--samples":
            guard let value = arguments.next(), let sampleCount = Int(value), sampleCount > 0 else {
                exitWithError("--samples requires a positive integer")
            }
            options.sampleCount = sampleCount
        case "--list":
            options.list = true
        case "-h", "--help":
            print(usage)
            exit(EXIT_SUCCESS)
        default:
            exitWithError("unknown argument '\(argument)'")
        }
    }

    return options
}

private let options = parseOptions(CommandLine.arguments.dropFirst())
private let configuration = options.smoke ? Configuration.smoke : .full
private let sampleCount = options.sampleCount ?? configuration.sampleCount
private let benchmarks = makeBenchmarks(configuration: configuration).filter { benchmark in
    guard let filter = options.filter else {
        return true
    }
    return benchmark.name.range(of: filter, options: .caseInsensitive) != nil
}

guard !benchmarks.isEmpty else {
    exitWithError("no benchmark names contain '\(options.filter ?? "")'")
}

if options.list {
    for benchmark in benchmarks {
        print(benchmark.name)
    }
    exit(EXIT_SUCCESS)
}

print("Gangline benchmark suite (\(options.smoke ? "smoke" : "full"), \(sampleCount) samples)")
print("Active logical processors: \(ProcessInfo.processInfo.activeProcessorCount)")
print("Timings are informational; deterministic result checks are mandatory.\n")

for benchmark in benchmarks {
    await run(benchmark, sampleCount: sampleCount)
}
