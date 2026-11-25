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
import Synchronization

/// Direct acquisition/release is deliberately confined to benchmark controls.
@usableFromInline
protocol RawLockTable: LockTable {
    func acquire(at slot: Int)
    func release(at slot: Int)
}

@usableFromInline
protocol SlotLockCell: ~Copyable, SendableMetatype {
    init()
    func acquire()
    func release()
    var isUnlocked: Bool { get }
}

@usableFromInline
struct ByteLock: ~Copyable, SlotLockCell {
    @usableFromInline let state = Atomic(UInt8(0))

    @usableFromInline init() {}

    @inlinable
    func acquire() {
        while true {
            while state.load(ordering: .relaxed) != 0 {}
            if state.compareExchange(expected: 0, desired: 1, successOrdering: .acquiring,
                                     failureOrdering: .relaxed).exchanged
            {
                return
            }
        }
    }

    @inlinable
    func release() {
        state.store(0, ordering: .releasing)
    }

    @usableFromInline var isUnlocked: Bool {
        state.load(ordering: .relaxed) == 0
    }
}

@usableFromInline
struct WordLock: ~Copyable, SlotLockCell {
    @usableFromInline let state = Atomic(UInt(0))

    @usableFromInline init() {}

    @inlinable
    func acquire() {
        while true {
            while state.load(ordering: .relaxed) != 0 {}
            if state.compareExchange(expected: 0, desired: 1, successOrdering: .acquiring,
                                     failureOrdering: .relaxed).exchanged
            {
                return
            }
        }
    }

    @inlinable
    func release() {
        state.store(0, ordering: .releasing)
    }

    @usableFromInline var isUnlocked: Bool {
        state.load(ordering: .relaxed) == 0
    }
}

/// The owner initialises each noncopyable cell at its final, aligned address.
/// Lock operations synchronise protected values, not the allocation's lifetime:
/// captures retain this owner, and users must join before inspecting/resetting.
@usableFromInline
final class LockStorage<Lock: SlotLockCell & ~Copyable>: RawLockTable, @unchecked Sendable {
    @usableFromInline let allocation: UnsafeMutableRawPointer
    @usableFromInline let slotCount: Int
    @usableFromInline let stride: Int

    init(count: Int, stride: Int) {
        precondition(count >= 0 && stride >= MemoryLayout<Lock>.stride)
        precondition(stride.isMultiple(of: MemoryLayout<Lock>.alignment))
        slotCount = count
        self.stride = stride
        allocation = .allocate(byteCount: max(1, count * stride), alignment: MemoryLayout<Lock>.alignment)
        for index in 0 ..< count {
            allocation.advanced(by: index * stride).bindMemory(to: Lock.self, capacity: 1).initialize(to: Lock())
        }
    }

    deinit {
        for index in 0 ..< slotCount {
            precondition(cell(at: index).pointee.isUnlocked)
            cell(at: index).deinitialize(count: 1)
        }
        allocation.deallocate()
    }

    @inlinable
    func cell(at slot: Int) -> UnsafeMutablePointer<Lock> {
        // Valid keys and the checked allocation size establish a fitting offset.
        allocation.advanced(by: slot &* stride).assumingMemoryBound(to: Lock.self)
    }

    @inlinable func acquire(at slot: Int) {
        cell(at: slot).pointee.acquire()
    }

    @inlinable func release(at slot: Int) {
        cell(at: slot).pointee.release()
    }

    @inlinable
    func withLock<Result: ~Copyable, Failure: Error>(
        at slot: Int,
        _ body: () throws(Failure) -> Result
    ) throws(Failure) -> Result {
        defer { withExtendedLifetime(self) {} }
        let pointer = cell(at: slot)
        pointer.pointee.acquire()
        defer { pointer.pointee.release() }
        return try body()
    }
}

/// Matched hand-written packed-bit control, independent of the public owner.
@usableFromInline
final class RawBitmapLockTable: RawLockTable, @unchecked Sendable {
    @usableFromInline let allocation: UnsafeMutableRawPointer
    @usableFromInline let slotCount: Int
    @usableFromInline let wordCount: Int
    @usableFromInline let stride: Int

    init(count: Int, stride: Int) {
        slotCount = count
        wordCount = count / UInt.bitWidth + (count % UInt.bitWidth == 0 ? 0 : 1)
        self.stride = stride
        allocation = .allocate(byteCount: max(1, wordCount * stride), alignment: MemoryLayout<Atomic<UInt>>.alignment)
        for word in 0 ..< wordCount {
            allocation.advanced(by: word * stride).bindMemory(to: Atomic<UInt>.self, capacity: 1).initialize(to: Atomic(0))
        }
    }

    deinit {
        for word in 0 ..< wordCount {
            allocation.advanced(by: word * stride).assumingMemoryBound(to: Atomic<UInt>.self).deinitialize(count: 1)
        }
        allocation.deallocate()
    }

    @inlinable
    func acquire(at slot: Int) {
        let word = allocation.advanced(by: (slot / UInt.bitWidth) &* stride).assumingMemoryBound(to: Atomic<UInt>.self)
        let mask = UInt(1) << (slot % UInt.bitWidth)
        while true {
            while word.pointee.load(ordering: .relaxed) & mask != 0 {}
            if word.pointee.bitwiseOr(mask, ordering: .acquiring).oldValue & mask == 0 {
                return
            }
        }
    }

    @inlinable
    func release(at slot: Int) {
        let word = allocation.advanced(by: (slot / UInt.bitWidth) &* stride).assumingMemoryBound(to: Atomic<UInt>.self)
        word.pointee.bitwiseAnd(~(UInt(1) << (slot % UInt.bitWidth)), ordering: .releasing)
    }

    @inlinable
    func withLock<Result: ~Copyable, E: Error>(at slot: Int, _ body: () throws(E) -> Result) throws(E) -> Result {
        defer { withExtendedLifetime(self) {} }
        acquire(at: slot)
        defer { release(at: slot) }
        return try body()
    }
}
