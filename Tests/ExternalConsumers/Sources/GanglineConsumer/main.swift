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

let shape = Shape(2, 3)
let source: Pull<2, Never, Int> = fill(shape: shape, repeating: 21).map { $0 * 2 }

precondition(source.shape == shape)
precondition(source.produce(at: Index([1, 2])) == 42)

let storage = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
storage.initialize(repeating: 0)
defer {
    storage.deinitialize()
    storage.deallocate()
}

let view = MutableStorageView(
    source: Pull(shape: shape, from: UnsafeBufferPointer(storage)),
    sink: Push(shape: shape, into: storage)
)
view.sink.consume(99, at: Index([1, 2]))
precondition(view.shape == shape)
precondition(view.source.produce(at: Index([1, 2])) == 99)

let scratchCount = ReduceAllStrategy.tree.scratchCount(for: source.shape.size)
let workspace = UnsafeMutableBufferPointer<Int>.allocate(capacity: scratchCount)
workspace.initialize(repeating: 0)
defer {
    workspace.deinitialize()
    workspace.deallocate()
}

let scratch = MutableStorageView(
    source: Pull(from: UnsafeBufferPointer(workspace)),
    sink: Push(into: workspace)
)
/// Route the scalar commit into existing storage without aliasing the source.
let output = scatter(into: view.sink, shape: Shape()) { _ in Index(0, 0) }
source.reduceAll(0, +, into: output, scratch: scratch, strategy: .tree, using: .sequential())
precondition(storage[0] == 252)
source.reduceAll(10, +, into: output, scratch: scratch, strategy: .tree, using: .sequential())
precondition(storage[0] == 262)

checkSixSourceProductionComposition()

// Colliding cotangent contributions update existing values in serial order.
let contributions = Pull(from: [(Index(0, 0), 2), (Index(0, 0), 3), (Index(1, 2), 4)])
let subtracting = Push(into: view, combining: -)
scatter(into: subtracting, shape: contributions.shape)
    .drain(from: contributions, using: .sequential())
precondition(storage[0] == 257)
precondition(storage[5] == 95)
