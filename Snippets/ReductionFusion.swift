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

func reductionFusion() -> [Double] {
    let source = Pull(from: [2, 4, 6, 8])
    let scratchCount = ReduceAllStrategy.tree.scratchCount(for: source.shape.size)
    let workspace = UnsafeMutableBufferPointer<Int>.allocate(capacity: scratchCount)
    let result = UnsafeMutableBufferPointer<Double>.allocate(capacity: 3)
    workspace.initialize(repeating: 0)
    result.initialize(repeating: -1)
    defer {
        workspace.deinitialize()
        workspace.deallocate()
        result.deinitialize()
        result.deallocate()
    }
    let scratch = MutableStorageView(
        source: Pull(from: UnsafeBufferPointer(workspace)),
        sink: Push(into: workspace)
    )
    let destination = Push(into: result)

    let firstSlot = scatter(into: destination, shape: Shape()) { _ in Index(0) }
    let meanSink = firstSlot.contramap { (sum: Int) in
        Double(sum) / Double(source.shape.size)
    }
    source.reduceAll(0, +, into: meanSink, scratch: scratch, strategy: .tree, using: .sequential())

    let lastSlot = scatter(into: destination.reversed(), shape: Shape()) { _ in Index(0) }
    source.reduceAll(
        0, +,
        into: lastSlot.contramap { (sum: Int) in Double(sum) },
        scratch: scratch, strategy: .tree, using: .sequential()
    )
    let middleSlot = scatter(into: destination, shape: Shape()) { _ in Index(1) }
    source.reduceAll(
        0, +, into: middleSlot.contramap { (sum: Int) in Double(sum) },
        scratch: scratch, strategy: .chunked(chunkCount: 2), using: .sequential()
    )
    return Array(result)
}

// snippet.end

@Test
func reductionFusionExample() {
    #expect(reductionFusion() == [5, 20, 20])
}
