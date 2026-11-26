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
import Synchronization
import Testing

private enum ExpansionFailure: Error, Equatable {
    case offset
    case value
    case sink
}

private final class ExpansionVisit: Sendable {
    let count = Atomic(0)
}

@Suite("Segmented expansion")
struct SegmentedExpansionTests {
    @Test func repeatedBoundariesSkipLeadingInteriorAndTrailingEmpties() async {
        let values = Pull(from: [100, 10, 200, 20, 300])
        let expanded = values.expand(offsets: Pull(from: [0, 0, 2, 2, 5, 5]), to: 5)
        #expect(expanded.shape == Shape(5))
        #expect(Array(expanded, using: .sequential()) == [10, 10, 20, 20, 20])
        #expect(await Array(expanded, using: .parallel()) == [10, 10, 20, 20, 20])
    }

    @Test func changesOnlyTheSelectedAxis() async {
        let values = Pull(from: [1, 2, 3, 4, 5, 6]).reshape(to: Shape(2, 3))
        let rows = values.expand(along: 0, offsets: Pull(from: [0, 2, 3]), to: 3)
        let columns = values.expand(offsets: Pull(from: [0, 1, 1, 4]), to: 4)
        #expect(rows.shape == Shape(3, 3))
        #expect(columns.shape == Shape(2, 4))
        #expect(await Array(rows, using: .parallel()) == [1, 2, 3, 1, 2, 3, 4, 5, 6])
        #expect(await Array(columns, using: .parallel()) == [1, 3, 3, 3, 4, 6, 6, 6])
    }

    @Test func emptyResultsDoNotEvaluateMetadataOrValues() throws {
        let offsets = Pull<1, ExpansionFailure, Int>(shape: Shape(3)) {
            _ throws(ExpansionFailure) in throw .offset
        }
        let values = Pull<2, ExpansionFailure, Int>(shape: Shape(1, 2)) {
            _ throws(ExpansionFailure) in throw .value
        }
        let allEmpty = values.expand(offsets: offsets, to: 0)
        #expect(allEmpty.shape == Shape(1, 0))
        #expect(try Array(allEmpty, using: .sequential()).isEmpty)

        let noSegments = fill(shape: Shape(0), repeating: 1)
            .expand(offsets: Pull(from: [0]), to: 0)
        #expect(noSegments.shape == Shape(0))
        #expect(Array(noSegments, using: .sequential()).isEmpty)

        let emptyRows = Pull<2, ExpansionFailure, Int>(shape: Shape(0, 2)) {
            _ throws(ExpansionFailure) in throw .value
        }.expand(offsets: offsets, to: 4)
        #expect(emptyRows.shape == Shape(0, 4))
        #expect(try Array(emptyRows, using: .sequential()).isEmpty)
    }

    @Test func lazinessAndRepeatedProductionDoNotCache() {
        let reads = Atomic(0)
        let productions = Atomic(0)
        let offsets = Pull(shape: Shape(3)) { index in
            reads.wrappingAdd(1, ordering: .relaxed)
            return index[0] * 3
        }
        let values = Pull(shape: Shape(2)) { index in
            productions.wrappingAdd(1, ordering: .relaxed)
            return index[0] + 10
        }
        let result = values.expand(offsets: offsets, to: 6)
        #expect(reads.load(ordering: .relaxed) == 0)
        #expect(productions.load(ordering: .relaxed) == 0)
        #expect(result.produce(at: Index(4)) == 11)
        #expect(result.produce(at: Index(5)) == 11)
        #expect(result.produce(at: Index(4)) == 11)
        #expect(reads.load(ordering: .relaxed) == 3)
        #expect(productions.load(ordering: .relaxed) == 3)
    }

    @Test func singletonNeedsNoOffsetReadsAndLargeIndicesDoNotOverflow() throws {
        let offsets = Pull<1, ExpansionFailure, Int>(shape: Shape(2)) {
            _ throws(ExpansionFailure) in throw .offset
        }
        let singleton = fill(shape: Shape(1), repeating: 42).setFailureType(to: ExpansionFailure.self)
        let repeated = singleton.expand(offsets: offsets, to: Int.max)
        #expect(try repeated.produce(at: Index(Int.max - 1)) == 42)

        let boundaries = indices(shape: Shape(Int.max)).map { $0[0] }
        let segments = indices(shape: Shape(Int.max - 1)).map { $0[0] }
        let expanded = segments.expand(offsets: boundaries, to: Int.max - 1)
        #expect(expanded.produce(at: Index(0)) == 0)
        #expect(expanded.produce(at: Index(Int.max - 2)) == Int.max - 2)
    }

    @Test func firstOffsetFailurePreventsValueProductionAndValueFailurePropagates() async {
        let offsetReads = Atomic(0)
        let valueReads = Atomic(0)
        let badOffsets = Pull<1, ExpansionFailure, Int>(shape: Shape(4)) { _ throws(ExpansionFailure) in
            offsetReads.wrappingAdd(1, ordering: .relaxed)
            throw .offset
        }
        let values = Pull<1, ExpansionFailure, Int>(shape: Shape(3)) { _ throws(ExpansionFailure) in
            valueReads.wrappingAdd(1, ordering: .relaxed)
            throw .value
        }
        let badLookup = values.expand(offsets: badOffsets, to: 3)
        #expect(throws: ExpansionFailure.offset) { try badLookup.produce(at: Index(2)) }
        #expect(offsetReads.load(ordering: .relaxed) == 1)
        #expect(valueReads.load(ordering: .relaxed) == 0)

        let badValue = values.expand(offsets: Pull(from: [0, 1, 2, 3]), to: 3)
        #expect(throws: ExpansionFailure.value) { try badValue.produce(at: Index(1)) }
        #expect(valueReads.load(ordering: .relaxed) == 1)
        await #expect(throws: ExpansionFailure.value) { try await Array(badValue, using: .parallel()) }
    }

    @Test(arguments: [0, 1])
    func transposeOfSegmentedSumAlongEitherAxis(axis: Int) {
        let offsets = Pull(from: [0, 1, 1, 4, 5])
        let source = Pull(shape: Shape(5, 5)) { $0[0] * 5 + $0[1] + 1 }
        let sums = source.reduce(along: axis, segments: .offsets(offsets), 0, +)
        let weights = Pull(shape: sums.shape) { $0[0] - 2 * $0[1] }
        let left = Array(zip(sums, weights).map(*), using: .sequential()).reduce(0, +)
        let expanded = weights.expand(along: axis, offsets: offsets, to: 5)
        let right = Array(zip(source, expanded).map(*), using: .sequential()).reduce(0, +)
        let segmentIDs = [0, 2, 2, 2, 3]
        var control = 0
        for row in 0 ..< 5 {
            for column in 0 ..< 5 {
                let weight = axis == 0 ? segmentIDs[row] - 2 * column : row - 2 * segmentIDs[column]
                control += (row * 5 + column + 1) * weight
            }
        }
        #expect(left == control)
        #expect(right == control)
    }

    @Test(arguments: [0, 1], [false, true])
    func terminalProducesOncePerNonemptySegmentAndWritesEverySlot(axis: Int, parallel: Bool) async {
        let sourceShape = axis == 0 ? Shape(3, 2) : Shape(2, 3)
        let outputShape = axis == 0 ? Shape(5, 2) : Shape(2, 5)
        let productions = (0 ..< sourceShape.size).map { _ in ExpansionVisit() }
        let writes = (0 ..< outputShape.size).map { _ in ExpansionVisit() }
        let offsetReads = Atomic(0)
        let output = TestStorage(repeating: -1, count: outputShape.size)
        let values = Pull(shape: sourceShape) { index in
            productions[sourceShape.linearize(index)].count.wrappingAdd(1, ordering: .relaxed)
            return 10 * index[1 - axis] + index[axis]
        }
        let offsets = Pull(shape: Shape(4)) { index in
            offsetReads.wrappingAdd(1, ordering: .relaxed)
            return [0, 2, 2, 5][index[0]]
        }
        let sink = Push(shape: outputShape) { index, value in
            let slot = outputShape.linearize(index)
            // Avoid conflicting writes even if a regression visits a slot twice.
            if writes[slot].count.wrappingAdd(1, ordering: .relaxed).oldValue == 0 {
                output[slot] = value
            }
        }.reversed(along: axis)
        if parallel {
            await values.expand(along: axis, offsets: offsets, into: sink, using: .parallel(), with: .init(maximumTaskCount: 3))
        } else {
            values.expand(along: axis, offsets: offsets, into: sink, using: .sequential())
        }

        #expect(offsetReads.load(ordering: .relaxed) == 2 * sourceShape.size)
        for slot in productions.indices {
            let segment = sourceShape.delinearize(slot)[axis]
            #expect(productions[slot].count.load(ordering: .relaxed) == (segment == 1 ? 0 : 1))
        }
        for slot in writes.indices {
            let index = outputShape.delinearize(slot)
            #expect(writes[slot].count.load(ordering: .relaxed) == 1)
            #expect(output[slot] == 10 * index[1 - axis] + (index[axis] < 3 ? 2 : 0))
        }
    }

    @Test func terminalVisitsEmptySegmentsButNotAnEmptySourceDomain() throws {
        let reads = Atomic(0)
        let offsets = Pull<1, ExpansionFailure, Int>(shape: Shape(3)) { _ in
            reads.wrappingAdd(1, ordering: .relaxed)
            return 0
        }
        let values = Pull<1, ExpansionFailure, Int>(shape: Shape(2)) {
            _ throws(ExpansionFailure) in throw .value
        }
        let sink = Push<1, ExpansionFailure, Int>(shape: Shape(0)) {
            _, _ throws(ExpansionFailure) in throw .sink
        }
        try values.expand(offsets: offsets, into: sink, using: .sequential())
        #expect(reads.load(ordering: .relaxed) == 4)

        let unusedOffsets = Pull<1, ExpansionFailure, Int>(shape: Shape(1)) {
            _ throws(ExpansionFailure) in throw .offset
        }
        let noSegments = Pull<1, ExpansionFailure, Int>(shape: Shape(0)) {
            _ throws(ExpansionFailure) in throw .value
        }
        try noSegments.expand(offsets: unusedOffsets, into: sink, using: .sequential())
    }

    @Test(arguments: 0 ..< 4, [false, true])
    func terminalStopsAtTheFirstFailureWithinASegment(stage: Int, parallel: Bool) async {
        let reads = Atomic(0)
        let productions = Atomic(0)
        let writes = Atomic(0)
        let offsets = Pull<1, ExpansionFailure, Int>(shape: Shape(2)) { index throws(ExpansionFailure) in
            reads.wrappingAdd(1, ordering: .relaxed)
            if index[0] == stage {
                throw .offset
            }
            return 3 * index[0]
        }
        let values = Pull<1, ExpansionFailure, Int>(shape: Shape(1)) { _ throws(ExpansionFailure) in
            productions.wrappingAdd(1, ordering: .relaxed)
            if stage == 2 {
                throw .value
            }
            return 7
        }
        let output = TestStorage(repeating: -1, count: 3)
        let sink = Push<1, ExpansionFailure, Int>(shape: Shape(3)) { index, value throws(ExpansionFailure) in
            writes.wrappingAdd(1, ordering: .relaxed)
            if index[0] == 1 {
                throw .sink
            }
            output[index[0]] = value
        }
        let expected: ExpansionFailure = stage < 2 ? .offset : (stage == 2 ? .value : .sink)
        if parallel {
            await #expect(throws: expected) { try await values.expand(offsets: offsets, into: sink, using: .parallel()) }
        } else {
            #expect(throws: expected) { try values.expand(offsets: offsets, into: sink, using: .sequential()) }
        }
        #expect(reads.load(ordering: .relaxed) == min(stage + 1, 2))
        #expect(productions.load(ordering: .relaxed) == (stage >= 2 ? 1 : 0))
        #expect(writes.load(ordering: .relaxed) == (stage == 3 ? 2 : 0))
        #expect(Array(output.elements) == (stage == 3 ? [7, -1, -1] : [-1, -1, -1]))
    }

    @Test func terminalRequiresMatchingRetainedExtentsAndZeroExtentForNoSegments() async {
        await #expect(processExitsWith: .failure) {
            fill(shape: Shape(2, 3), repeating: 1).expand(
                offsets: Pull(from: [0, 1, 1, 2]), into: discard(shape: Shape(3, 2)), using: .sequential()
            )
        }
        await #expect(processExitsWith: .failure) {
            await fill(shape: Shape(0, 2), repeating: 1).expand(
                along: 0, offsets: Pull(from: [0]), into: discard(shape: Shape(3, 2)), using: .parallel()
            )
        }
    }

    @Test func rejectsStructuralErrors() async {
        await #expect(processExitsWith: .failure) {
            _ = fill(shape: Shape(), repeating: 1).expand(offsets: Pull(from: [0, 1]), to: 1)
        }
        await #expect(processExitsWith: .failure) {
            _ = fill(shape: Shape(1), repeating: 1).expand(along: 1, offsets: Pull(from: [0, 1]), to: 1)
        }
        await #expect(processExitsWith: .failure) {
            _ = fill(shape: Shape(2), repeating: 1).expand(offsets: Pull(from: [0, 1]), to: 1)
        }
        await #expect(processExitsWith: .failure) {
            _ = fill(shape: Shape(1), repeating: 1).expand(offsets: Pull(from: [0, 0]), to: -1)
        }
        await #expect(processExitsWith: .failure) {
            _ = fill(shape: Shape(0), repeating: 1).expand(offsets: Pull(from: [0]), to: 1)
        }
    }
}
