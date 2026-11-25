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
#if canImport(Glibc)
    import Glibc
#else
    import Darwin
#endif

private enum Failure: Error, Equatable { case rejected }

enum LockTestLayout: CaseIterable, Sendable {
    case byte, word, paddedWord, bitmap, paddedBitmap

    func make(count: Int) -> any LockTable {
        switch self {
        case .byte: AtomicLockTable(count: count, cellWidth: .byte)
        case .word: AtomicLockTable(count: count)
        case .paddedWord: AtomicLockTable(count: count, cellWidth: .word, stride: 128)
        case .bitmap: BitmapLockTable(count: count)
        case .paddedBitmap: BitmapLockTable(count: count, wordStride: 128)
        }
    }
}

private final class Store: @unchecked Sendable {
    let values: UnsafeMutableBufferPointer<Int>

    init(count: Int) {
        values = .allocate(capacity: count)
        values.initialize(repeating: 0)
    }

    deinit {
        values.deinitialize()
        values.deallocate()
    }

    func view<let Rank: Int>(shape: Shape<Rank>) -> MutableStorageView<Rank, Int> {
        precondition(values.count == shape.size)
        return MutableStorageView(
            source: Pull(shape: shape) { [self] in values[shape.linearize($0)] },
            sink: Push(shape: shape) { [self] in values[shape.linearize($0)] = $1 }
        )
    }

    func slice(offset: Int, count: Int) -> MutableStorageView<1, Int> {
        MutableStorageView(
            source: Pull(shape: Shape(count)) { [self] in values[offset + $0[0]] },
            sink: Push(shape: Shape(count)) { [self] in values[offset + $0[0]] = $1 }
        )
    }
}

private final class MutexLocks: LockTable, Sendable {
    private final class Cell: Sendable { let lock = Mutex(()) }
    private let cells: [Cell]
    var slotCount: Int {
        cells.count
    }

    init(count: Int) {
        cells = (0 ..< count).map { _ in Cell() }
    }

    func withLock<Result: ~Copyable, E: Error>(at slot: Int, _ body: () throws(E) -> Result) throws(E) -> Result {
        try cells[slot].lock.withLock { _ throws(E) in try body() }
    }
}

private struct RemappedLocks: LockTable {
    let underlying: AtomicLockTable
    let slotCount: Int
    let offset: Int

    func withLock<Result: ~Copyable, E: Error>(at slot: Int, _ body: () throws(E) -> Result) throws(E) -> Result {
        try underlying.withLock(at: (offset + slot) % underlying.slotCount, body)
    }
}

private final class PThreadLocks: LockTable, @unchecked Sendable {
    let slotCount: Int
    private let cells: UnsafeMutablePointer<pthread_mutex_t>

    init(count: Int) {
        slotCount = count
        cells = .allocate(capacity: count)
        cells.initialize(repeating: pthread_mutex_t(), count: count)
        for slot in 0 ..< count {
            precondition(pthread_mutex_init(cells + slot, nil) == 0)
        }
    }

    deinit {
        for slot in 0 ..< slotCount {
            precondition(pthread_mutex_destroy(cells + slot) == 0)
        }
        cells.deinitialize(count: slotCount)
        cells.deallocate()
    }

    func withLock<Result: ~Copyable, E: Error>(at slot: Int, _ body: () throws(E) -> Result) throws(E) -> Result {
        precondition(pthread_mutex_lock(cells + slot) == 0)
        defer { precondition(pthread_mutex_unlock(cells + slot) == 0) }
        return try body()
    }
}

private final class RecordingLocks: LockTable, Sendable {
    let slotCount = 6
    let events = Mutex<[String]>([])
    let underlying = AtomicLockTable(count: 6, cellWidth: .word, stride: 8)

    func record(_ event: String) {
        events.withLock { $0.append(event) }
    }

    func withLock<Result: ~Copyable, E: Error>(at slot: Int, _ body: () throws(E) -> Result) throws(E) -> Result {
        try underlying.withLock(at: slot) { () throws(E) in
            record("enter:\(slot)")
            defer { record("leave:\(slot)") }
            return try body()
        }
    }
}

@Suite("Scoped lock tables")
struct LockTableTests {
    @Test func locksBeforeReadingAndKeepsTheWholeUpdateInScope() {
        let locks = RecordingLocks()
        let current = Mutex(10)
        let view = MutableStorageView(
            source: Pull(shape: Shape(2, 3)) { _ in
                locks.record("read")
                return current.withLock { $0 }
            },
            sink: Push(shape: Shape(2, 3)) { _, value in
                locks.record("write")
                current.withLock { $0 = value }
            }
        )
        let updating = Push(into: view, combining: { (old: Int, incoming: Int) in
            locks.record("combine")
            return old - incoming
        }).synchronized(using: locks)
        #expect(locks.events.withLock { $0.isEmpty })
        updating.consume(3, at: Index(1, 2))
        #expect(current.withLock { $0 } == 7)
        #expect(locks.events.withLock { $0 } == ["enter:5", "read", "combine", "write", "leave:5"])
    }

    @Test func typedFailureReleasesBeforePropagationAndSkipsReplacement() {
        let locks = RecordingLocks()
        let storage = Store(count: 6)
        let updating = Push(into: storage.view(shape: Shape(2, 3)), combining: {
            (old: Int, incoming: Int) throws(Failure) in
            locks.record("combine")
            if incoming < 0 {
                throw .rejected
            }
            return old + incoming
        }).synchronized(using: locks)
        #expect(throws: Failure.rejected) { try updating.consume(-1, at: Index(1, 2)) }
        #expect(locks.events.withLock { $0 } == ["enter:5", "combine", "leave:5"])
        #expect(locks.underlying.withLock(at: 5) { true })
        #expect(Array(storage.values) == [0, 0, 0, 0, 0, 0])
        #expect(throws: Never.self) { try updating.consume(9, at: Index(1, 2)) }
        #expect(storage.values[5] == 9)
    }

    @Test(arguments: LockTestLayout.allCases)
    func scopedBodiesCanBorrowLocalStateAndReturnNoncopyableValues(layout: LockTestLayout) throws {
        struct Token: ~Copyable { let value: Int }
        let locks = layout.make(count: 1)
        var local = [Int]()
        let token = locks.withLock(at: 0) {
            local.append(42)
            return Token(value: local[0])
        }
        #expect(token.value == 42)
        #expect(local == [42])
        #expect(locks.withLock(at: 0) { true })
        #expect(throws: Failure.rejected) {
            try locks.withLock(at: 0) { () throws(Failure) in throw .rejected }
        }
        #expect(locks.withLock(at: 0) { 17 } == 17)
        let mutexes = MutexLocks(count: 1)
        #expect(throws: Failure.rejected) {
            try mutexes.withLock(at: 0) { () throws(Failure) in throw .rejected }
        }
        #expect(mutexes.withLock(at: 0) { 17 } == 17)
    }

    @Test(arguments: LockTestLayout.allCases)
    func repeatedDestinationsRunOnce(layout: LockTestLayout) async {
        await checkConcurrentUpdates(using: layout.make(count: 130))
    }

    @Test func repeatedDestinationsWithSubstitutableProviders() async {
        await checkConcurrentUpdates(using: PThreadLocks(count: 17))
        let oneLock = AtomicLockTable(count: 1, cellWidth: .word, stride: 8)
        await checkConcurrentUpdates(using: RemappedLocks(underlying: oneLock, slotCount: 17, offset: 0))
    }

    private func checkConcurrentUpdates(using locks: some LockTable) async {
        let count = locks.slotCount
        let storage = Store(count: count)
        let calls = Atomic(0)
        let updating = Push(into: storage.view(shape: Shape(count)), combining: { (old: Int, incoming: Int) in
            calls.wrappingAdd(1, ordering: .relaxed)
            return old + incoming
        }).synchronized(using: locks)
        let copy = updating
        let contributions = indices(shape: Shape(4096)).map { (Index($0[0] % count), 1) }
        let context = MulticoreContext(maximumTaskCount: 4)
        async let first: Void = scatter(into: updating, shape: contributions.shape)
            .drain(from: contributions, using: .parallel(), with: context)
        async let second: Void = scatter(into: copy, shape: contributions.shape)
            .drain(from: contributions, using: .parallel(), with: context)
        _ = await (first, second)
        let expected = (0 ..< count).map { bin in 2 * ((4096 - 1 - bin) / count + 1) }
        #expect(Array(storage.values) == expected)
        #expect(calls.load(ordering: .relaxed) == 8192)
    }

    @Test func aliasedViewsCanShareCanonicalLockKeys() async {
        let storage = Store(count: 3)
        let locks = AtomicLockTable(count: 3, cellWidth: .word, stride: 128)
        let first = Push(into: storage.slice(offset: 1, count: 2), combining: +)
            .synchronized(using: RemappedLocks(underlying: locks, slotCount: 2, offset: 1))
        let second = Push(into: storage.view(shape: Shape(3)), combining: +).synchronized(using: locks)
        let shape = Shape(2048)
        let a = fill(shape: shape, repeating: (Index(0), 1))
        let b = fill(shape: shape, repeating: (Index(1), 1))
        async let left: Void = scatter(into: first, shape: shape).drain(from: a, using: .parallel())
        async let right: Void = scatter(into: second, shape: shape).drain(from: b, using: .parallel())
        _ = await (left, right)
        #expect(Array(storage.values) == [0, 4096, 0])
    }

    @Test(arguments: LockTestLayout.allCases)
    func parallelFailureJoinsAndLeavesAllLocksReusable(layout: LockTestLayout) async {
        let locks = layout.make(count: 1)
        let storage = Store(count: 1)
        let calls = Atomic(0)
        let completed = Atomic(0)
        let updating = Push(into: storage.view(shape: Shape()), combining: {
            (old: Int, incoming: Int) throws(Failure) in
            calls.wrappingAdd(1, ordering: .relaxed)
            if incoming < 0 {
                throw .rejected
            }
            completed.wrappingAdd(1, ordering: .relaxed)
            return old + incoming
        }).synchronized(using: locks)
        let contributions = indices(shape: Shape(1024)).map { (Index(), $0[0] == 0 ? -1 : 1) }
            .setFailureType(to: Failure.self)
        await #expect(throws: Failure.rejected) {
            try await scatter(into: updating, shape: contributions.shape)
                .drain(from: contributions, using: .parallel(), with: MulticoreContext(maximumTaskCount: 4))
        }
        #expect(locks.withLock(at: 0) { true })
        #expect(calls.load(ordering: .relaxed) == completed.load(ordering: .relaxed) + 1)
        #expect(storage.values[0] == completed.load(ordering: .relaxed))
        #expect(throws: Never.self) { try updating.consume(1, at: Index()) }
        #expect(storage.values[0] == completed.load(ordering: .relaxed))
    }

    @Test(arguments: LockTestLayout.allCases)
    func supportsScalarEmptyAndSpareCapacity(layout: LockTestLayout) {
        let locks = layout.make(count: 3)
        let scalar = Store(count: 1)
        let sink = Push(into: scalar.view(shape: Shape()), combining: +).synchronized(using: locks)
        sink.drain(from: fill(shape: Shape(), repeating: 19), using: .sequential())
        #expect(scalar.values[0] == 19)
        let empty = Store(count: 0)
        let emptySink = Push(into: empty.view(shape: Shape(0, 4)), combining: +)
            .synchronized(using: layout.make(count: 0))
        emptySink.drain(from: fill(shape: emptySink.shape, repeating: 1), using: .sequential())
    }

    @Test func adapterRetainsStorageAndLocksUntilReleased() {
        weak var owner: Store?
        weak var lockOwner: AtomicLockTable?
        var sink: Push<1, Never, Int>? = {
            let store = Store(count: 1)
            let locks = AtomicLockTable(count: 1, cellWidth: .word, stride: 8)
            owner = store
            lockOwner = locks
            return Push(into: store.view(shape: Shape(1)), combining: +).synchronized(using: locks)
        }()
        #expect(owner != nil && lockOwner != nil)
        sink?.consume(42, at: Index(0))
        #expect(owner?.values[0] == 42)
        sink = nil
        #expect(owner == nil && lockOwner == nil)
    }

    @Test func adapterRetainsBitmapOwnerUntilReleased() {
        weak var owner: BitmapLockTable?
        var sink: Push<1, Never, Int>? = {
            let table = BitmapLockTable(count: 1, wordStride: MemoryLayout<UInt>.stride)
            owner = table
            return discard(shape: Shape(1), as: Int.self).synchronized(using: table)
        }()
        #expect(owner != nil)
        sink?.consume(42, at: Index(0))
        sink = nil
        #expect(owner == nil)
    }

    @Test func scopesKeepTheOwnerThroughUnlockWhenTheBodyDropsItsHandle() {
        func check<Locks: LockTable & AnyObject>(_ make: () -> Locks) {
            var handle: Locks? = make()
            weak var owner: Locks?
            owner = handle
            handle!.withLock(at: 0) {
                handle = nil
                #expect(owner != nil)
            }
            #expect(owner == nil)

            var failingHandle: Locks? = make()
            weak var failingOwner: Locks?
            failingOwner = failingHandle
            #expect(throws: Failure.rejected) {
                try failingHandle!.withLock(at: 0) { () throws(Failure) in
                    failingHandle = nil
                    #expect(failingOwner != nil)
                    throw .rejected
                }
            }
            #expect(failingOwner == nil)
        }
        check { AtomicLockTable(count: 1, cellWidth: .byte, stride: 1) }
        check { AtomicLockTable(count: 1, cellWidth: .word, stride: 8) }
        check { BitmapLockTable(count: 1, wordStride: 8) }
    }

    @Test(arguments: [0, 1, UInt.bitWidth - 1, UInt.bitWidth, UInt.bitWidth + 1, 2 * UInt.bitWidth + 1])
    func bitmapCapacityAndWordBoundaries(count: Int) {
        let table = BitmapLockTable(count: count, wordStride: 24)
        #expect(table.slotCount == count)
        #expect(table.wordStride == 24)
        #expect(table.wordCount == count / UInt.bitWidth + (count % UInt.bitWidth == 0 ? 0 : 1))
        for slot in 0 ..< count {
            #expect(table.withLock(at: slot) { slot } == slot)
        }
    }

    @Test func bitmapKeepsDistinctBitsIndependentAcrossThrowingScopes() {
        let table = BitmapLockTable(count: UInt.bitWidth + 1, wordStride: 8)
        // These concrete locks are independent even within a backing word.
        table.withLock(at: 0) {
            table.withLock(at: UInt.bitWidth - 1) {
                #expect(throws: Failure.rejected) {
                    try table.withLock(at: 1) { () throws(Failure) in throw .rejected }
                }
                table.withLock(at: UInt.bitWidth) {
                    #expect(table.withLock(at: 1) { true })
                }
            }
        }
        for slot in [0, 1, UInt.bitWidth - 1, UInt.bitWidth] {
            #expect(table.withLock(at: slot) { true })
        }
    }

    @Test func permitsAlignedNonPowerOfTwoStrides() {
        let bytes = AtomicLockTable(count: 3, cellWidth: .byte, stride: 3)
        let words = AtomicLockTable(count: 3, cellWidth: .word, stride: 24)
        #expect(bytes.slotCount == 3 && bytes.stride == 3)
        #expect(words.slotCount == 3 && words.stride == 24)
        for slot in 0 ..< 3 {
            #expect(bytes.withLock(at: slot) { words.withLock(at: slot) { slot } } == slot)
        }
    }

    @Test func compactDefaultsUseTheSelectedAtomicStorageStride() {
        let count = UInt.bitWidth + 1
        let words = AtomicLockTable(count: count)
        let explicitWords = AtomicLockTable(count: count, cellWidth: .word)
        let bytes = AtomicLockTable(count: count, cellWidth: .byte)
        let bitmap = BitmapLockTable(count: count)
        #expect(words.cellWidth == .word && explicitWords.cellWidth == .word)
        #expect(bytes.cellWidth == .byte)
        #expect(words.stride == MemoryLayout<Atomic<UInt>>.stride)
        #expect(explicitWords.stride == words.stride)
        #expect(bytes.stride == MemoryLayout<Atomic<UInt8>>.stride)
        #expect(bitmap.wordStride == MemoryLayout<Atomic<UInt>>.stride)
        #expect(bitmap.wordCount == 2)
        func check(_ table: some LockTable) {
            #expect(table.slotCount == count)
            #expect(table.withLock(at: 0) { 17 } == 17)
            #expect(table.withLock(at: count - 1) { 42 } == 42)
        }
        check(words)
        check(explicitWords)
        check(bytes)
        check(bitmap)
    }

    @Test(arguments: LockTestLayout.allCases)
    func rankThreeDrainPreservesTheDestinationMapping(layout: LockTestLayout) async {
        let shape = Shape(2, 3, 4)
        let store = Store(count: shape.size)
        let sink = Push(into: store.view(shape: shape), combining: +)
            .synchronized(using: layout.make(count: shape.size))
        await sink.drain(from: indices(shape: shape).map { shape.linearize($0) + 1 }, using: .parallel())
        #expect(Array(store.values) == Array(1 ... shape.size))
    }

    @Test func rejectsInsufficientLogicalCapacity() async {
        await #expect(processExitsWith: .failure) {
            _ = discard(shape: Shape(2, 3), as: Int.self)
                .synchronized(using: AtomicLockTable(count: 5, cellWidth: .word, stride: 8))
        }
        await #expect(processExitsWith: .failure) {
            _ = discard(shape: Shape(2, 3), as: Int.self)
                .synchronized(using: BitmapLockTable(count: 5, wordStride: 8))
        }
    }

    @Test func rejectsInvalidLayoutsBeforeAllocation() async {
        await #expect(processExitsWith: .failure) {
            _ = AtomicLockTable(count: -1, cellWidth: .byte, stride: 1)
        }
        await #expect(processExitsWith: .failure) {
            _ = AtomicLockTable(count: 1, cellWidth: .word, stride: 1)
        }
        await #expect(processExitsWith: .failure) {
            _ = AtomicLockTable(count: 1, cellWidth: .word, stride: 9)
        }
        await #expect(processExitsWith: .failure) {
            _ = AtomicLockTable(count: Int.max, cellWidth: .word, stride: 8)
        }
        await #expect(processExitsWith: .failure) {
            _ = BitmapLockTable(count: -1, wordStride: 8)
        }
        await #expect(processExitsWith: .failure) {
            _ = BitmapLockTable(count: 1, wordStride: 1)
        }
        await #expect(processExitsWith: .failure) {
            _ = BitmapLockTable(count: 1, wordStride: 9)
        }
        await #expect(processExitsWith: .failure) {
            _ = BitmapLockTable(count: Int.max, wordStride: Int.max - 7)
        }
    }
}
