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
import Testing

// snippet.example

func synchronizedHistogram() async -> [Int] {
    let bins = UnsafeMutableBufferPointer<Int>.allocate(capacity: 4)
    bins.initialize(repeating: 0)
    defer {
        bins.deinitialize()
        bins.deallocate()
    }
    let view = MutableStorageView(source: Pull(from: UnsafeBufferPointer(bins)), sink: Push(into: bins))
    let locks = AtomicLockTable(count: 4)
    let updating = Push(into: view, combining: +).synchronized(using: locks)
    let contributions = indices(shape: Shape(9)).map { (Index($0[0] % 4), 1) }
    await scatter(into: updating, shape: contributions.shape)
        .drain(from: contributions, using: .parallel())
    return Array(bins)
}

// snippet.end

func lockLayouts(count: Int) -> (AtomicLockTable, AtomicLockTable, BitmapLockTable, BitmapLockTable) {
    // snippet.layouts

    let compact = AtomicLockTable(count: count, cellWidth: .byte)
    let padded = AtomicLockTable(count: count, cellWidth: .word, stride: 128)
    let bitmap = BitmapLockTable(count: count)
    let paddedBitmap = BitmapLockTable(count: count, wordStride: 128)

    // snippet.end

    return (compact, padded, bitmap, paddedBitmap)
}

@Test func synchronizedHistogramExample() async {
    #expect(await synchronizedHistogram() == [3, 2, 2, 2])
    func check(_ locks: some LockTable) {
        #expect(locks.slotCount == 65)
        #expect(locks.withLock(at: 64) { 17 } == 17)
    }
    let (compact, padded, bitmap, paddedBitmap) = lockLayouts(count: 65)
    check(compact)
    check(padded)
    check(bitmap)
    check(paddedBitmap)
}
