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

    var rank3Count: Int {
        rank3Shape.size
    }

    static let full = Configuration(
        sampleCount: 7,
        rank1Count: 1 << 20,
        rank2Side: 1 << 10,
        rank3Shape: Shape<3>([128, 128, 64])
    )

    static let smoke = Configuration(
        sampleCount: 1,
        rank1Count: 1 << 12,
        rank2Side: 1 << 6,
        rank3Shape: Shape<3>([16, 16, 16])
    )
}

private struct Benchmark {
    let name: String
    let elementCount: Int
    let expected: Double
    let run: () async -> Double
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
    let source = Pull(shape: Shape<1>([output.count])) { index in Double(index[0]) }
    await source.map(pointwiseValue).drain(into: output, using: Seq.self)
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runVisibleFourMaps<B: Backend>(
    _ output: UnsafeMutableBufferPointer<Double>,
    using _: B.Type
) async -> Double where B.Failure == Never {
    let source = Pull(shape: Shape<1>([output.count])) { index in Double(index[0]) }
    let pipeline = source
        .map { $0 * 2 }
        .map { $0 + 1 }
        .map { $0 * $0 }
        .map { $0 - 3 }
    await pipeline.drain(into: output, using: B.self)
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runConcreteSeqFourMaps(
    _ output: UnsafeMutableBufferPointer<Double>
) async -> Double {
    // This concrete implementation controls the adjacent specialization benchmark.
    let source = Pull(shape: Shape<1>([output.count])) { index in Double(index[0]) }
    let pipeline = source
        .map { $0 * 2 }
        .map { $0 + 1 }
        .map { $0 * $0 }
        .map { $0 - 3 }
    await pipeline.drain(into: output, using: Seq.self)
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runOpaqueFourMaps(
    _ output: UnsafeMutableBufferPointer<Double>
) async -> Double {
    await makeOpaquePointwisePipeline(count: output.count)
        .drain(into: output, using: Seq.self)
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runRankTwo(
    side: Int,
    _ output: UnsafeMutableBufferPointer<Double>
) async -> Double {
    let source = Pull(shape: Shape<2>([side, side])) { index in
        Double(index[0] * side + index[1])
    }
    await source.map(pointwiseValue).drain(into: output, using: Seq.self)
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
    await source.map(pointwiseValue).drain(into: output, using: Seq.self)
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runReshape(
    side: Int,
    _ output: UnsafeMutableBufferPointer<Double>
) async -> Double {
    let source = Pull(shape: Shape<2>([side, side])) { index in
        Double(index[0] * side + index[1])
    }
    await source
        .reshape(to: Shape<1>([output.count]))
        .map(pointwiseValue)
        .drain(into: output, using: Seq.self)
    return output[0] + output[output.count - 1]
}

@inline(never)
private func runBitwiseArray(count: Int) async -> Double {
    let source = Pull(shape: Shape<1>([count])) { index in
        pointwiseValue(Double(index[0]))
    }
    let array = await Array(source, using: Seq.self)
    return array[0] + array[array.count - 1]
}

@inline(never)
private func runNontrivialArray(count: Int) async -> Double {
    let source = Pull(shape: Shape<1>([count])) { index in
        BoxedDouble(pointwiseValue(Double(index[0])))
    }
    let array = await Array(source, using: Seq.self)
    return array[0].value + array[array.count - 1].value
}

@inline(never)
private func runHeavy<B: Backend>(
    _ output: UnsafeMutableBufferPointer<Double>,
    using _: B.Type
) async -> Double where B.Failure == Never {
    let source = Pull(shape: Shape<1>([output.count])) { index in
        heavyValue(Double(index[0]))
    }
    await source.drain(into: output, using: B.self)
    return output[0] + output[output.count - 1]
}

private func seconds(_ duration: Duration) -> Double {
    let components = duration.components
    return Double(components.seconds) + Double(components.attoseconds) / 1e18
}

private func makeBenchmarks(configuration: Configuration) -> [Benchmark] {
    let count = configuration.rank1Count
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
    let nontrivialCount = max(2, count / 16)
    let expectedNontrivial = pointwiseValue(0) + pointwiseValue(Double(nontrivialCount - 1))

    return [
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
            await runVisibleFourMaps(genericSeqOutput.value, using: Seq.self)
        },
        Benchmark(name: "opaque / 4 maps / Seq", elementCount: count, expected: expectedPointwise) {
            await runOpaqueFourMaps(opaqueOutput.value)
        },
        Benchmark(name: "generic / 4 maps / Par", elementCount: count, expected: expectedPointwise) {
            await runVisibleFourMaps(parallelOutput.value, using: Par.self)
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
            await runHeavy(heavySequentialOutput.value, using: Seq.self)
        },
        Benchmark(name: "heavier body / Par", elementCount: count, expected: expectedHeavy) {
            await runHeavy(heavyParallelOutput.value, using: Par.self)
        },
    ]
}

private func run(_ benchmark: Benchmark, sampleCount: Int) async {
    let warmupResult = await benchmark.run()
    precondition(warmupResult == benchmark.expected, "\(benchmark.name) produced an incorrect result")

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
    let median = samples[samples.count / 2]
    let label = benchmark.name.padding(toLength: 38, withPad: " ", startingAt: 0)
    print("\(label) \(String(format: "%10.3f", median)) ns/element")
}

private let smoke = CommandLine.arguments.dropFirst().contains("--smoke")
private let configuration = smoke ? Configuration.smoke : .full

print("Gangline benchmark suite (\(smoke ? "smoke" : "full"), \(configuration.sampleCount) samples)")
print("Timings are informational; deterministic result checks are mandatory.\n")

for benchmark in makeBenchmarks(configuration: configuration) {
    await run(benchmark, sampleCount: configuration.sampleCount)
}
