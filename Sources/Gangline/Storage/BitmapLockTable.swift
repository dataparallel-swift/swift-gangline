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

import Synchronization

/// Owned CPU spinlocks packing one logical lock into each bit of native words.
///
/// Handles share stable atomic storage. Distinct bits are distinct locks, but
/// their atomic operations contend on the same word and cache line. Word padding
/// cannot separate bits within a word. This trades storage footprint against
/// contention; it is not a fastest-default policy. See <doc:SynchronizedUpdates>.
/// The locks are nonrecursive, have no fairness guarantee and ignore cancellation.
public final class BitmapLockTable: LockTable, @unchecked Sendable {
    /// The number of independently locked logical slots, excluding spare bits.
    public let slotCount: Int
    /// The byte distance between successive atomic `UInt` words.
    public let wordStride: Int
    /// The number of backing words, including a possibly partial final word.
    public let wordCount: Int

    /// Only atomic operations access the initialised words. A scoped call
    /// borrows this owner through release; no raw lock state escapes publicly.
    @usableFromInline
    let _allocation: UnsafeMutableRawPointer

    /// Allocates an unlocked bitmap covering exactly `count` logical slots.
    ///
    /// `count` must be nonnegative. `wordStride` must fit an atomic `UInt` and
    /// be a multiple of its alignment. The allocation size must fit in `Int`.
    /// Adjacent slots share a word; stride changes spacing between words only.
    /// The default packs backing words at their natural storage stride, with
    /// no extra inter-word padding. It is a baseline, not a performance preset.
    public init(count: Int, wordStride: Int = MemoryLayout<Atomic<UInt>>.stride) {
        precondition(count >= 0, "bitmap lock table requires a nonnegative slot count")
        precondition(wordStride >= MemoryLayout<Atomic<UInt>>.stride &&
            wordStride.isMultiple(of: MemoryLayout<Atomic<UInt>>.alignment),
            "bitmap lock table word stride must fit and align an atomic UInt")
        // Avoid count + bitWidth - 1, which can overflow for a valid count.
        let words = count / UInt.bitWidth + (count % UInt.bitWidth == 0 ? 0 : 1)
        let (bytes, overflow) = words.multipliedReportingOverflow(by: wordStride)
        precondition(!overflow, "bitmap lock table allocation size overflows Int")
        slotCount = count
        self.wordStride = wordStride
        wordCount = words
        _allocation = .allocate(byteCount: max(1, bytes), alignment: MemoryLayout<Atomic<UInt>>.alignment)
        for word in 0 ..< words {
            _allocation.advanced(by: word * wordStride).bindMemory(to: Atomic<UInt>.self, capacity: 1)
                .initialize(to: Atomic(0))
        }
    }

    deinit {
        for word in 0 ..< wordCount {
            _allocation.advanced(by: word * wordStride).assumingMemoryBound(to: Atomic<UInt>.self)
                .deinitialize(count: 1)
        }
        _allocation.deallocate()
    }

    /// Executes the body under the slot's bit lock, releasing on typed failure.
    ///
    /// Requires a slot in `0..<slotCount`, without a per-acquisition bounds check.
    /// Retries acquisition only; the body executes once and must not recursively
    /// acquire the same bit. A waiting acquisition does not check cancellation.
    @inlinable
    public func withLock<Result: ~Copyable, Failure: Error>(
        at slot: Int,
        _ body: () throws(Failure) -> Result
    ) throws(Failure) -> Result {
        // The callback can drop the caller's last handle. Register this before
        // unlocking so the allocation survives the final atomic operation.
        defer {
            withExtendedLifetime(self) {}
        }
        let word = _allocation.advanced(by: (slot / UInt.bitWidth) &* wordStride)
            .assumingMemoryBound(to: Atomic<UInt>.self)
        let mask = UInt(1) << (slot % UInt.bitWidth)
        while true {
            while word.pointee.load(ordering: .relaxed) & mask != 0 {}
            if word.pointee.bitwiseOr(mask, ordering: .acquiring).oldValue & mask == 0 {
                break
            }
        }
        // A store would erase other held bits. The release RMW clears only ours;
        // intervening RMWs on other bits preserve the word's release sequence.
        defer {
            word.pointee.bitwiseAnd(~mask, ordering: .releasing)
        }
        return try body()
    }
}
