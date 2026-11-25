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

/// Owned CPU spinlocks with one atomic cell per logical slot.
///
/// Handles share the same stable storage; copying a reference does not copy locks.
/// The compact default uses native-word cells without extra inter-cell padding.
/// Width and stride are layout choices, not performance presets.
/// These locks are nonrecursive, have no fairness guarantee, and do not observe
/// task cancellation. Keep bodies short and synchronous. See
/// <doc:SynchronizedUpdates> for contention, false sharing and progress limits.
public final class AtomicLockTable: LockTable, @unchecked Sendable {
    /// The storage width of each independently acquired atomic cell.
    public enum CellWidth: Sendable {
        /// An atomic `UInt8`.
        case byte
        /// An atomic native `UInt`.
        case word
    }

    /// The number of independently locked logical slots.
    public let slotCount: Int
    /// The selected atomic cell width.
    public let cellWidth: CellWidth
    /// The byte distance between successive atomic cells.
    public let stride: Int

    /// The immutable allocation is exclusively accessed as initialised atomic
    /// cells. Scoped calls borrow this owner through release; no state escapes.
    @usableFromInline
    let _allocation: UnsafeMutableRawPointer

    /// Allocates compact unlocked cells, using native words by default.
    ///
    /// Cells use the selected atomic type's natural storage stride, with no
    /// extra inter-cell padding. This is a baseline layout, not a performance
    /// recommendation. For explicit spacing, use ``init(count:cellWidth:stride:)``.
    /// `count` must be nonnegative and the allocation size must fit in `Int`.
    public convenience init(count: Int, cellWidth: CellWidth = .word) {
        let stride = switch cellWidth {
        case .byte: MemoryLayout<Atomic<UInt8>>.stride
        case .word: MemoryLayout<Atomic<UInt>>.stride
        }
        self.init(count: count, cellWidth: cellWidth, stride: stride)
    }

    /// Allocates unlocked cells at stable addresses.
    ///
    /// `count` must be nonnegative. `stride` must be at least the cell's storage
    /// stride and a multiple of its alignment. The allocation size must fit in
    /// `Int`. Padding separates cells, not the protected data's cache lines.
    public init(count: Int, cellWidth: CellWidth, stride: Int) {
        let minimum: Int
        let alignment: Int
        switch cellWidth {
        case .byte:
            minimum = MemoryLayout<Atomic<UInt8>>.stride
            alignment = MemoryLayout<Atomic<UInt8>>.alignment
        case .word:
            minimum = MemoryLayout<Atomic<UInt>>.stride
            alignment = MemoryLayout<Atomic<UInt>>.alignment
        }
        precondition(count >= 0, "atomic lock table requires a nonnegative slot count")
        precondition(stride >= minimum && stride.isMultiple(of: alignment),
                     "atomic lock table stride must fit and align its atomic cell")
        let (bytes, overflow) = count.multipliedReportingOverflow(by: stride)
        precondition(!overflow, "atomic lock table allocation size overflows Int")
        slotCount = count
        self.cellWidth = cellWidth
        self.stride = stride
        _allocation = .allocate(byteCount: max(1, bytes), alignment: alignment)
        for slot in 0 ..< count {
            let address = _allocation.advanced(by: slot * stride)
            switch cellWidth {
            case .byte: address.bindMemory(to: Atomic<UInt8>.self, capacity: 1).initialize(to: Atomic(0))
            case .word: address.bindMemory(to: Atomic<UInt>.self, capacity: 1).initialize(to: Atomic(0))
            }
        }
    }

    deinit {
        for slot in 0 ..< slotCount {
            let address = _allocation.advanced(by: slot * stride)
            switch cellWidth {
            case .byte: address.assumingMemoryBound(to: Atomic<UInt8>.self).deinitialize(count: 1)
            case .word: address.assumingMemoryBound(to: Atomic<UInt>.self).deinitialize(count: 1)
            }
        }
        _allocation.deallocate()
    }

    /// Executes the body under the slot's lock, releasing on typed failure.
    ///
    /// Requires a slot in `0..<slotCount`, without a per-acquisition bounds check.
    /// Retries acquisition only; the body executes once and must not recursively
    /// acquire the same lock. A waiting acquisition does not check cancellation.
    @inlinable
    public func withLock<Result: ~Copyable, Failure: Error>(
        at slot: Int,
        _ body: () throws(Failure) -> Result
    ) throws(Failure) -> Result {
        // The callback can drop the caller's last handle. Keep the allocation
        // alive through the inner unlock defer, not just pointer extraction.
        defer { withExtendedLifetime(self) {} }
        let address = _allocation.advanced(by: slot &* stride)
        switch cellWidth {
        case .byte:
            let cell = address.assumingMemoryBound(to: Atomic<UInt8>.self)
            while true {
                while cell.pointee.load(ordering: .relaxed) != 0 {}
                if cell.pointee.compareExchange(
                    expected: 0,
                    desired: 1,
                    successOrdering: .acquiring,
                    failureOrdering: .relaxed
                ).exchanged {
                    break
                }
            }
            defer {
                cell.pointee.store(0, ordering: .releasing)
            }
            return try body()
        case .word:
            let cell = address.assumingMemoryBound(to: Atomic<UInt>.self)
            while true {
                while cell.pointee.load(ordering: .relaxed) != 0 {}
                if cell.pointee.compareExchange(
                    expected: 0,
                    desired: 1,
                    successOrdering: .acquiring,
                    failureOrdering: .relaxed
                ).exchanged {
                    break
                }
            }
            defer {
                cell.pointee.store(0, ordering: .releasing)
            }
            return try body()
        }
    }
}
