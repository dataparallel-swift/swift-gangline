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
@testable import GanglineLockControls
import GanglineSequential

@inline(never)
func rawCodegenUpdate(_ locks: borrowing LockStorage<WordLock>, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    for slot in 0 ..< count {
        let pointer = locks.cell(at: slot)
        pointer.pointee.acquire()
        values[slot] += 1
        pointer.pointee.release()
    }
}

@inline(never)
func scopedCodegenUpdate(_ locks: borrowing AtomicLockTable, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    for slot in 0 ..< count {
        locks.withLock(at: slot) { values[slot] += 1 }
    }
}

@inline(never)
func pushCodegenUpdate(_ locks: borrowing AtomicLockTable, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    let buffer = UnsafeMutableBufferPointer(start: values, count: count)
    let view = MutableStorageView(source: Pull(from: UnsafeBufferPointer(buffer)), sink: Push(into: buffer))
    let updating = Push(into: view, combining: +).synchronized(using: locks)
    updating.drain(from: fill(shape: Shape(count), repeating: 1), using: .sequential())
}

@_cdecl("slot_locks_raw_update")
func rawCodegenEntry(_ owner: UnsafeMutableRawPointer, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    rawCodegenUpdate(Unmanaged<LockStorage<WordLock>>.fromOpaque(owner).takeUnretainedValue(), values, count)
}

@_cdecl("slot_locks_scoped_update")
func scopedCodegenEntry(_ owner: UnsafeMutableRawPointer, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    scopedCodegenUpdate(Unmanaged<AtomicLockTable>.fromOpaque(owner).takeUnretainedValue(), values, count)
}

@_cdecl("slot_locks_push_update")
func pushCodegenEntry(_ owner: UnsafeMutableRawPointer, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    pushCodegenUpdate(Unmanaged<AtomicLockTable>.fromOpaque(owner).takeUnretainedValue(), values, count)
}

@inline(never)
func rawBitmapCodegenUpdate(_ locks: borrowing RawBitmapLockTable, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    for slot in 0 ..< count {
        locks.acquire(at: slot)
        values[slot] += 1
        locks.release(at: slot)
    }
}

@inline(never)
func scopedBitmapCodegenUpdate(_ locks: borrowing BitmapLockTable, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    for slot in 0 ..< count {
        locks.withLock(at: slot) { values[slot] += 1 }
    }
}

@inline(never)
func pushBitmapCodegenUpdate(_ locks: borrowing BitmapLockTable, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    let buffer = UnsafeMutableBufferPointer(start: values, count: count)
    let view = MutableStorageView(source: Pull(from: UnsafeBufferPointer(buffer)), sink: Push(into: buffer))
    let updating = Push(into: view, combining: +).synchronized(using: locks)
    updating.drain(from: fill(shape: Shape(count), repeating: 1), using: .sequential())
}

@_cdecl("slot_locks_raw_bitmap_update")
func rawBitmapCodegenEntry(_ owner: UnsafeMutableRawPointer, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    rawBitmapCodegenUpdate(Unmanaged<RawBitmapLockTable>.fromOpaque(owner).takeUnretainedValue(), values, count)
}

@_cdecl("slot_locks_scoped_bitmap_update")
func scopedBitmapCodegenEntry(_ owner: UnsafeMutableRawPointer, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    scopedBitmapCodegenUpdate(Unmanaged<BitmapLockTable>.fromOpaque(owner).takeUnretainedValue(), values, count)
}

@_cdecl("slot_locks_push_bitmap_update")
func pushBitmapCodegenEntry(_ owner: UnsafeMutableRawPointer, _ values: UnsafeMutablePointer<Double>, _ count: Int) {
    pushBitmapCodegenUpdate(Unmanaged<BitmapLockTable>.fromOpaque(owner).takeUnretainedValue(), values, count)
}
