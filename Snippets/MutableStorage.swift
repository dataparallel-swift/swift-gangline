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

func mutableStorage() async -> [Int] {
    let shape = Shape<2>([2, 3])
    let buffer = UnsafeMutableBufferPointer<Int>.allocate(capacity: shape.size)
    buffer.initialize(repeating: 0)
    defer {
        buffer.deinitialize()
        buffer.deallocate()
    }

    let view = MutableStorageView(
        source: Pull(shape: shape, from: UnsafeBufferPointer(buffer)),
        sink: Push(shape: shape, into: buffer)
    )
    let values = indices(shape: shape).map { shape.linearize($0) + 1 }
    await view.sink.drain(from: values, using: Seq.self)
    return await Array(view.source, using: Seq.self)
}

// snippet.end

@Test
func mutableStorageExample() async {
    #expect(await mutableStorage() == [1, 2, 3, 4, 5, 6])
}
