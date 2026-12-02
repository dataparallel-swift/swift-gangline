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
import GanglineCodegenFixtures
import GanglineSequential

@_cdecl("gangline_codegen_index_scalar")
public func scalarIndexProbe() -> Int {
    crossModuleScalarIndex(Index())
}

@_cdecl("gangline_codegen_index_vector")
public func vectorIndexProbe(_ component: Int) -> Int {
    crossModuleVectorIndex(Index(component))
}

@_cdecl("gangline_codegen_index_volume")
public func volumeIndexProbe(_ first: Int, _ second: Int, _ third: Int) -> Int {
    crossModuleVolumeIndex(Index(first, second, third))
}

@_cdecl("gangline_codegen_index_visible")
public func visibleIndexSum(_ first: Int, _ second: Int) -> Int {
    let index: Index<2> = Index([first, second])
    return index[0] &+ index[1]
}

@_cdecl("gangline_codegen_index_cross_module")
public func crossModuleIndexSumProbe(_ first: Int, _ second: Int) -> Int {
    let index: Index<2> = Index([first, second])
    return crossModuleIndexSum(index)
}

@_cdecl("gangline_codegen_visible_pipeline")
public func visiblePipeline(_ offset: Int) -> Double {
    let source = Pull(shape: Shape(Int.max)) { index in
        Double(index[0])
    }
    let doubled = source.map { $0 * 2 }
    let incremented = doubled.map { $0 + 1 }
    let squared = incremented.map { $0 * $0 }
    let index: Index<1> = Index([offset])
    return squared.produce(at: index)
}

@_cdecl("gangline_codegen_opaque_pipeline")
public func opaquePipeline(_ offset: Int) -> Double {
    let index: Index<1> = Index([offset])
    return makeOpaqueCodegenPipeline().produce(at: index)
}

@_cdecl("gangline_codegen_sync_terminal")
public func visibleSynchronousTerminal(_ output: UnsafeMutablePointer<Double>, _ count: Int) {
    let source = Pull(shape: Shape(count)) { index in Double(index[0]) }
        .map { $0 * 2 }
        .map { $0 + 1 }
    source.drain(into: UnsafeMutableBufferPointer(start: output, count: count), using: .sequential())
}

public func visibleRankTwoDrain(
    _ shape: Shape<2>,
    _ input: UnsafeBufferPointer<Float>,
    _ output: UnsafeMutableBufferPointer<Float>
) {
    Pull(shape: shape, from: input).map { $0 + 1 }.drain(into: output, using: .sequential())
}

public func visibleRankTwoBufferSink(
    _ rows: Int, _ output: UnsafeMutableBufferPointer<Float>
) {
    let shape = Shape(rows, 8)
    let input = Pull(shape: shape) { Float($0[0]) + Float($0[1]) }
    Push(shape: shape, into: output).drain(from: input, using: .sequential())
}

public func visibleRankTwoViewSink(
    _ rows: Int, _ output: UnsafeMutableBufferPointer<Float>
) {
    let shape = Shape(rows, 8)
    let input = Pull(shape: shape) { Float($0[0]) + Float($0[1]) }
    let view = MutableStorageView(shape: shape, buffer: output)
    view.sink.drain(from: input, using: .sequential())
}

public func visibleRankTwoViewScatter(
    _ rows: Int, _ routes: UnsafeBufferPointer<Int>, _ output: UnsafeMutableBufferPointer<Float>
) {
    let shape = Shape(rows, 8)
    let input = Pull(shape: shape) { Float($0[0]) + Float($0[1]) }
    let view = MutableStorageView(shape: shape, buffer: output)
    let updating = Push(into: view, combining: +)
    nonisolated(unsafe) let routes = routes
    let indices = Pull(shape: shape) { index in Index(routes[index[0]], index[1]) }
    scatter(into: updating, at: indices).drain(from: input, using: .sequential())
}

public func visibleRankTwoDirectCombiningScatter(
    _ rows: Int, _ routes: UnsafeBufferPointer<Int>, _ output: UnsafeMutableBufferPointer<Float>
) {
    let shape = Shape(rows, 8)
    precondition(output.count == shape.size, "buffer count must equal the shape size")
    let input = Pull(shape: shape) { Float($0[0]) + Float($0[1]) }
    nonisolated(unsafe) let routes = routes
    nonisolated(unsafe) let output = output
    let updating = Push(shape: shape) { index, value in
        output[shape.linearize(index)] += value
    }
    let indices = Pull(shape: shape) { index in Index(routes[index[0]], index[1]) }
    scatter(into: updating, at: indices).drain(from: input, using: .sequential())
}

public func visibleRankOneDecode(_ shape: Shape<1>, _ offset: Int) -> Int {
    shape.delinearize(offset)[0]
}

public func visibleCombiningUpdate(
    _ input: UnsafeBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    let storage = MutableStorageView(output)
    let updating = Push(into: storage, combining: +)
    updating.drain(from: Pull(from: input), using: .sequential())
}

public func directCombiningUpdate(
    _ input: UnsafeBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    precondition(input.count == output.count)
    for index in input.indices {
        output[index] += input[index]
    }
}

public func visibleCombiningScatter(
    _ bins: UnsafeBufferPointer<Int>, _ input: UnsafeBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    let storage = MutableStorageView(output)
    let updating = Push(into: storage, combining: +)
    let contributions = zip(Pull(from: bins), Pull(from: input)).map { bin, value in (Index(bin), value) }
    scatter(into: updating, shape: contributions.shape)
        .drain(from: contributions, using: .sequential())
}

public func visibleCombiningReplacement(_ output: UnsafeMutablePointer<Double>, _ incoming: Double) {
    let buffer = UnsafeMutableBufferPointer(start: output, count: 1)
    let storage = MutableStorageView(buffer)
    let replacing = Push(into: storage, combining: { (_: Double, incoming: Double) in incoming })
    replacing.consume(incoming, at: Index(0))
}

public func visibleCombiningReferenceReplacement(
    _ output: UnsafeMutableBufferPointer<AnyObject>, _ index: Int, _ incoming: AnyObject
) {
    let storage = MutableStorageView(output)
    let replacing = Push(into: storage, combining: { (_: AnyObject, incoming: AnyObject) in incoming })
    replacing.consume(incoming, at: Index(index))
}

public func directReferenceReplacement(
    _ output: UnsafeMutableBufferPointer<AnyObject>, _ index: Int, _ incoming: AnyObject
) {
    output[index] = incoming
}

public func visibleZipFour(
    _ a: UnsafeBufferPointer<Double>, _ b: UnsafeBufferPointer<Double>,
    _ c: UnsafeBufferPointer<Double>, _ d: UnsafeBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    let combined = zip(Pull(from: a), Pull(from: b), Pull(from: c), Pull(from: d))
    combined.map { a, b, c, d in (a + b) * (c + d) }
        .drain(into: output, using: .sequential())
}

public func visibleZipFive(
    _ a: UnsafeBufferPointer<Double>, _ b: UnsafeBufferPointer<Double>,
    _ c: UnsafeBufferPointer<Double>, _ d: UnsafeBufferPointer<Double>,
    _ e: UnsafeBufferPointer<Double>, _ output: UnsafeMutableBufferPointer<Double>
) {
    let combined = zip(Pull(from: a), Pull(from: b), Pull(from: c), Pull(from: d), Pull(from: e))
    combined.map { a, b, c, d, e in (a + b) * (c + d) + e }
        .drain(into: output, using: .sequential())
}

public func visibleZipSix(
    _ a: UnsafeBufferPointer<Double>, _ b: UnsafeBufferPointer<Double>,
    _ c: UnsafeBufferPointer<Double>, _ d: UnsafeBufferPointer<Double>,
    _ e: UnsafeBufferPointer<Double>, _ f: UnsafeBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    let combined = zip(Pull(from: a), Pull(from: b), Pull(from: c), Pull(from: d), Pull(from: e), Pull(from: f))
    combined.map { a, b, c, d, e, f in (a + b) * (c + d) + e * f }
        .drain(into: output, using: .sequential())
}

public func visibleContrazipFour(
    _ input: UnsafeBufferPointer<Double>,
    _ a: UnsafeMutableBufferPointer<Double>, _ b: UnsafeMutableBufferPointer<Double>,
    _ c: UnsafeMutableBufferPointer<Double>, _ d: UnsafeMutableBufferPointer<Double>
) {
    let sink = contrazip(Push(into: a), Push(into: b), Push(into: c), Push(into: d))
    let values = Pull(from: input)
    let source = values.map { ($0, $0 * 2, $0 * 3, $0 * 4) }
    sink.drain(from: source, using: .sequential())
}

public func visibleContrazipFive(
    _ input: UnsafeBufferPointer<Double>,
    _ a: UnsafeMutableBufferPointer<Double>, _ b: UnsafeMutableBufferPointer<Double>,
    _ c: UnsafeMutableBufferPointer<Double>, _ d: UnsafeMutableBufferPointer<Double>,
    _ e: UnsafeMutableBufferPointer<Double>
) {
    let sink = contrazip(Push(into: a), Push(into: b), Push(into: c), Push(into: d), Push(into: e))
    let values = Pull(from: input)
    let source = values.map { ($0, $0 * 2, $0 * 3, $0 * 4, $0 * 5) }
    sink.drain(from: source, using: .sequential())
}

public func visibleContrazipSix(
    _ input: UnsafeBufferPointer<Double>,
    _ a: UnsafeMutableBufferPointer<Double>, _ b: UnsafeMutableBufferPointer<Double>,
    _ c: UnsafeMutableBufferPointer<Double>, _ d: UnsafeMutableBufferPointer<Double>,
    _ e: UnsafeMutableBufferPointer<Double>, _ f: UnsafeMutableBufferPointer<Double>
) {
    let sink = contrazip(Push(into: a), Push(into: b), Push(into: c), Push(into: d), Push(into: e), Push(into: f))
    let values = Pull(from: input)
    let source = values.map { ($0, $0 * 2, $0 * 3, $0 * 4, $0 * 5, $0 * 6) }
    sink.drain(from: source, using: .sequential())
}

public func visibleContramapFour(
    _ input: UnsafeBufferPointer<Double>, _ a: UnsafeBufferPointer<Double>,
    _ b: UnsafeBufferPointer<Double>, _ c: UnsafeBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    let sink: Push<1, Never, Double> = Push(into: output).contramap(with: Pull(from: a), Pull(from: b), Pull(from: c)) {
        input, a, b, c in (input + a) * (b + c)
    }
    sink.drain(from: Pull(from: input), using: .sequential())
}

public func visibleContramapFive(
    _ input: UnsafeBufferPointer<Double>, _ a: UnsafeBufferPointer<Double>,
    _ b: UnsafeBufferPointer<Double>, _ c: UnsafeBufferPointer<Double>,
    _ d: UnsafeBufferPointer<Double>, _ output: UnsafeMutableBufferPointer<Double>
) {
    let sink: Push<1, Never, Double> = Push(into: output).contramap(
        with: Pull(from: a), Pull(from: b), Pull(from: c), Pull(from: d)
    ) { input, a, b, c, d in (input + a) * (b + c) + d }
    sink.drain(from: Pull(from: input), using: .sequential())
}

public func visibleContramapSix(
    _ input: UnsafeBufferPointer<Double>, _ a: UnsafeBufferPointer<Double>,
    _ b: UnsafeBufferPointer<Double>, _ c: UnsafeBufferPointer<Double>,
    _ d: UnsafeBufferPointer<Double>, _ e: UnsafeBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    let sink: Push<1, Never, Double> = Push(into: output).contramap(
        with: Pull(from: a), Pull(from: b), Pull(from: c), Pull(from: d), Pull(from: e)
    ) { input, a, b, c, d, e in (input + a) * (b + c) + d * e }
    sink.drain(from: Pull(from: input), using: .sequential())
}

public func visibleSynchronousRouting(
    _ input: UnsafeBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>,
    split: Int
) {
    let parts = Pull(from: input).slice(0 ..< input.count).split(at: split)
    let sinks = Push(into: output).shifted(by: 0, count: output.count).split(at: split)
    concat(sinks.left, sinks.right)
        .drain(from: concat(parts.left, parts.right).map { $0 * 2 }, using: .sequential())
}

public func visibleSynchronousValueScatter(
    _ input: UnsafeBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    let source = Pull(from: input)
    let count = input.count
    let contributions = zip(indices(shape: source.shape), source).map { index, value in
        (Index(count - 1 - index[0]), value * 2)
    }
    scatter(into: Push(into: output), shape: source.shape)
        .drain(from: contributions, using: .sequential())
}

public func visibleSynchronousIndexedGather(
    _ input: UnsafeBufferPointer<Double>,
    _ routes: UnsafeBufferPointer<Index<1>>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    gather(Pull(from: input), at: Pull(from: routes))
        .map { $0 * 2 }
        .drain(into: output, using: .sequential())
}

public func visibleSynchronousIndexedScatter(
    _ input: UnsafeBufferPointer<Double>,
    _ routes: UnsafeBufferPointer<Index<1>>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    scatter(into: Push(into: output), at: Pull(from: routes))
        .drain(from: Pull(from: input).map { $0 * 2 }, using: .sequential())
}

public func visibleBorrowedRouteGather(
    _ input: UnsafeBufferPointer<Double>, _ routes: UnsafeBufferPointer<Int>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    gather(Pull(from: input), at: Pull(from: routes).map { Index($0) })
        .map { $0 * 2 }
        .drain(into: output, using: .sequential())
}

public func visibleArrayRouteGather(
    _ input: UnsafeBufferPointer<Double>, _ routes: [Int],
    _ output: UnsafeMutableBufferPointer<Double>
) {
    gather(Pull(from: input), at: Pull(from: routes).map { Index($0) })
        .map { $0 * 2 }
        .drain(into: output, using: .sequential())
}

public func visibleBorrowedRouteScatterAdd(
    _ input: UnsafeBufferPointer<Double>, _ routes: UnsafeBufferPointer<Int>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    let storage = MutableStorageView(output)
    scatter(into: Push(into: storage, combining: +), at: Pull(from: routes).map { Index($0) })
        .drain(from: Pull(from: input), using: .sequential())
}

public func visibleArrayRouteScatterAdd(
    _ input: UnsafeBufferPointer<Double>, _ routes: [Int],
    _ output: UnsafeMutableBufferPointer<Double>
) {
    let storage = MutableStorageView(output)
    scatter(into: Push(into: storage, combining: +), at: Pull(from: routes).map { Index($0) })
        .drain(from: Pull(from: input), using: .sequential())
}

public func visibleSynchronousBroadcast(
    _ row: UnsafeBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>,
    rows: Int
) {
    let shape = Shape(rows, row.count)
    Push(shape: shape, into: output)
        .drain(from: Pull(from: row).broadcast(to: shape).map { $0 * 2 }, using: .sequential())
}

public func visibleSynchronousArray(_ count: Int) -> [Double] {
    let source = Pull(shape: Shape(count)) { index in Double(index[0]) }
        .map { $0 * 2 }
        .map { $0 + 1 }
    return Array(source, using: .sequential())
}

public final class ArrayProbeReference: Sendable {}

public func visibleSynchronousReferenceArray(_ count: Int, _ value: ArrayProbeReference) -> [ArrayProbeReference] {
    Array(fill(shape: Shape(count), repeating: value), using: .sequential())
}

public func visibleSynchronousChunkReduction(
    _ input: UnsafeBufferPointer<Double>,
    _ workspace: UnsafeMutableBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>,
    chunks: Int
) {
    let storage = MutableStorageView(workspace)
    Pull(from: input).reduceAll(
        0, { $0 + $1 }, into: Push<0, Never, Double>(shape: Shape(), into: output),
        scratch: storage, strategy: .chunked(chunkCount: chunks), using: .sequential()
    )
}

public func visibleSynchronousTreeReduction(
    _ input: UnsafeBufferPointer<Double>,
    _ workspace: UnsafeMutableBufferPointer<Double>,
    _ output: UnsafeMutableBufferPointer<Double>
) {
    let storage = MutableStorageView(workspace)
    Pull(from: input).reduceAll(
        0, { $0 + $1 }, into: Push<0, Never, Double>(shape: Shape(), into: output),
        scratch: storage, strategy: .tree, using: .sequential()
    )
}

public func visibleMatrixAxisReduction(_ output: UnsafeMutableBufferPointer<Double>, rows: Int, columns: Int) {
    let source = Pull(shape: Shape(rows, columns)) { Double($0[0] * 3 + $0[1]) }
    source.reduce(3.0, +).map { $0 * 0.5 + 1 }.drain(into: output, using: .sequential())
}

public func visibleVolumeAxisReduction(_ output: UnsafeMutableBufferPointer<Double>, planes: Int, rows: Int, columns: Int) {
    let source = Pull(shape: Shape(planes, rows, columns)) { Double($0[0] + $0[1] + $0[2]) }
    source.reduce(along: 0, 3.0, +).map { $0 * 0.5 + 1 }.drain(into: output, using: .sequential())
}

public func visibleSegmentOffsetsReduction(
    _ output: UnsafeMutableBufferPointer<Double>, offsets: UnsafeBufferPointer<Int>, rows: Int, columns: Int
) {
    let source = Pull(shape: Shape(rows, columns)) { Double($0[0] * 3 + $0[1]) }
    source.reduce(segments: .offsets(Pull(from: offsets)), 3.0, +)
        .map { $0 * 0.5 + 1 }.drain(into: output, using: .sequential())
}

public func visibleSegmentRangesReduction(
    _ output: UnsafeMutableBufferPointer<Double>, rows: Int, columns: Int, segmentCount: Int
) {
    let ranges = Pull(shape: Shape(segmentCount)) { index in
        index[0] * rows / segmentCount ..< (index[0] + 1) * rows / segmentCount
    }
    let source = Pull(shape: Shape(rows, columns)) { Double($0[0] * 3 + $0[1]) }
    source.reduce(along: 0, segments: .ranges(ranges), 3.0, +)
        .map { $0 * 0.5 + 1 }.drain(into: output, using: .sequential())
}
