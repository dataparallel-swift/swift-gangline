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

import Foundation
import Gangline
@testable import GanglineLockControls
import Synchronization

private extension RawLockTable {
    @inline(__always)
    func increment(_ values: Values, at index: Int) {
        acquire(at: index)
        values.increment(at: index)
        release(at: index)
    }
}

/// Disjoint slots or the corresponding lock protect writes. Join before reset,
/// inspection or deallocation. Padding here isolates value sharing from locks.
private final class Values: @unchecked Sendable {
    private let allocation: UnsafeMutableRawPointer
    let count: Int
    let stride: Int

    init(count: Int, stride: Int) {
        precondition(stride >= MemoryLayout<Double>.stride && stride.isMultiple(of: MemoryLayout<Double>.alignment))
        self.count = count
        self.stride = stride
        allocation = .allocate(byteCount: count * stride, alignment: 128)
        for index in 0 ..< count {
            allocation.advanced(by: index * stride).bindMemory(to: Double.self, capacity: 1).initialize(to: 0)
        }
    }

    deinit {
        for index in 0 ..< count {
            pointer(at: index).deinitialize(count: 1)
        }
        allocation.deallocate()
    }

    @inline(__always)
    private func pointer(at index: Int) -> UnsafeMutablePointer<Double> {
        // Routes/checks use valid indices into the size-checked allocation.
        allocation.advanced(by: index &* stride).assumingMemoryBound(to: Double.self)
    }

    @inline(__always)
    func increment(at index: Int) {
        pointer(at: index).pointee += 1
    }

    @inline(__always)
    func updating(using locks: some LockTable) -> Push<1, Never, Double> {
        let shape = Shape(count)
        let view = MutableStorageView(
            source: Pull(shape: shape) { [self] in pointer(at: $0[0]).pointee },
            sink: Push(shape: shape) { [self] in pointer(at: $0[0]).pointee = $1 }
        )
        return Push(into: view, combining: +).synchronized(using: locks)
    }

    func reset() {
        for index in 0 ..< count {
            pointer(at: index).pointee = 0
        }
    }

    func check(_ expected: [Double]) {
        precondition(expected.count == count)
        for index in 0 ..< count {
            precondition(pointer(at: index).pointee == expected[index])
        }
    }
}

private enum Routing: String, CaseIterable, Sendable {
    case disjoint, disjointWords, uniform, skewed, single

    @inline(__always)
    func destination(_ iteration: Int, worker: Int) -> Int {
        switch self {
        case .disjoint: worker
        case .disjointWords: worker * UInt.bitWidth
        case .uniform: mixedSlot(iteration)
        case .skewed: iteration % 10 == 0 ? mixedSlot(iteration) : 0
        case .single: 0
        }
    }

    @inline(__always)
    private func mixedSlot(_ iteration: Int) -> Int {
        var value = UInt64(iteration) &+ 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((value ^ (value >> 31)) & 4095)
    }

    func slotCount(workers: Int) -> Int {
        switch self {
        case .disjoint: workers
        case .disjointWords: workers * UInt.bitWidth
        case .uniform, .skewed: 4096
        case .single: 1
        }
    }
}

/// Observe overlap without a blocking rendezvous on the cooperative executor.
/// Only chunk boundaries touch these counters, not individual updates.
private final class Overlap: Sendable {
    let active = Atomic(0)
    let peak = Atomic(0)

    func begin() {
        let count = active.wrappingAdd(1, ordering: .relaxed).newValue
        var observed = peak.load(ordering: .relaxed)
        while observed < count {
            let result = peak.compareExchange(expected: observed, desired: count, ordering: .relaxed)
            if result.exchanged {
                break
            }
            observed = result.original
        }
    }

    func end() {
        active.wrappingSubtract(1, ordering: .relaxed)
    }
}

private func run(
    control: some RawLockTable, locks: some LockTable, values: Values, route: Routing, updates: Int, workers: Int,
    overlap: Overlap, implementation: Implementation
) async {
    await withTaskGroup(of: Void.self) { group in
        for worker in 0 ..< workers {
            let lower = updates * worker / workers
            let upper = updates * (worker + 1) / workers
            group.addTask {
                overlap.begin()
                switch implementation {
                case .raw:
                    for iteration in lower ..< upper {
                        control.increment(values, at: route.destination(iteration, worker: worker))
                    }
                case .scoped:
                    for iteration in lower ..< upper {
                        let slot = route.destination(iteration, worker: worker)
                        locks.withLock(at: slot) { values.increment(at: slot) }
                    }
                case .push:
                    let updating = values.updating(using: locks)
                    for iteration in lower ..< upper {
                        updating.consume(1, at: Index(route.destination(iteration, worker: worker)))
                    }
                }
                overlap.end()
            }
        }
    }
}

private enum Implementation: String, CaseIterable, Sendable {
    case raw, scoped, push
}

private enum LockKind: String, CaseIterable, Sendable { case byte, word, bitmap }

private func measure(
    kind: LockKind, padding: Int, valueStride: Int,
    route: Routing, updates: Int, workers: Int, samples: Int, implementation: Implementation
) async {
    let count = route.slotCount(workers: workers)
    let stride = max(kind == .byte ? 1 : MemoryLayout<UInt>.stride, padding)
    func sample(control: some RawLockTable, locks: some LockTable, bytes: Int) async {
        await measure(control: control, locks: locks, name: kind.rawValue, stride: stride, lockBytes: bytes,
                      valueStride: valueStride, route: route, updates: updates, workers: workers,
                      samples: samples, implementation: implementation)
    }
    switch kind {
    case .byte:
        await sample(control: LockStorage<ByteLock>(count: count, stride: stride),
                     locks: AtomicLockTable(count: count, cellWidth: .byte, stride: stride), bytes: count * stride)
    case .word:
        await sample(control: LockStorage<WordLock>(count: count, stride: stride),
                     locks: AtomicLockTable(count: count, cellWidth: .word, stride: stride), bytes: count * stride)
    case .bitmap:
        let locks = BitmapLockTable(count: count, wordStride: stride)
        await sample(control: RawBitmapLockTable(count: count, stride: stride), locks: locks,
                     bytes: locks.wordCount * stride)
    }
}

private func measure(
    control: some RawLockTable, locks: some LockTable, name: String, stride: Int, lockBytes: Int, valueStride: Int,
    route: Routing, updates: Int, workers: Int, samples: Int, implementation: Implementation
) async {
    let count = route.slotCount(workers: workers)
    let values = Values(count: count, stride: valueStride)
    var expected = [Double](repeating: 0, count: count)
    for worker in 0 ..< workers {
        for iteration in updates * worker / workers ..< updates * (worker + 1) / workers {
            expected[route.destination(iteration, worker: worker)] += 1
        }
    }
    var times: [Double] = []
    var overlaps: [Int] = []
    for sample in 0 ... samples {
        values.reset()
        let overlap = Overlap()
        let start = DispatchTime.now().uptimeNanoseconds
        await run(control: control, locks: locks, values: values, route: route, updates: updates, workers: workers,
                  overlap: overlap, implementation: implementation)
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        values.check(expected)
        if sample > 0 {
            times.append(Double(elapsed) / Double(updates))
            overlaps.append(overlap.peak.load(ordering: .relaxed))
        }
    }
    times.sort()
    print("\(route.rawValue),\(valueStride),\(name),\(stride),\(workers),\(updates),\(times[times.count / 2]),\(times[0]),\(times[times.count - 1]),\(lockBytes),\(overlaps.min()!),\(overlaps.max()!),\(implementation.rawValue)")
}

private func measureUnlocked(updates: Int, workers: Int, samples: Int) async {
    let values = Values(count: workers, stride: 128)
    let expected = (0 ..< workers).map { worker -> Double in
        let lower = updates * worker / workers
        let upper = updates * (worker + 1) / workers
        return Double(upper - lower)
    }
    var times: [Double] = []
    for sample in 0 ... samples {
        values.reset()
        let start = DispatchTime.now().uptimeNanoseconds
        await withTaskGroup(of: Void.self) { group in
            for worker in 0 ..< workers {
                let count = updates * (worker + 1) / workers - updates * worker / workers
                group.addTask {
                    for _ in 0 ..< count {
                        values.increment(at: worker)
                    }
                }
            }
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        values.check(expected)
        if sample > 0 {
            times.append(Double(elapsed) / Double(updates))
        }
    }
    times.sort()
    print("disjoint,128,none,0,\(workers),\(updates),\(times[times.count / 2]),\(times[0]),\(times[times.count - 1]),0,0,0,unlocked")
}

private func measureScheduling(workers: Int, samples: Int) async {
    var times: [UInt64] = []
    for sample in 0 ... samples {
        let start = DispatchTime.now().uptimeNanoseconds
        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< workers {
                group.addTask {}
            }
        }
        if sample > 0 {
            times.append(DispatchTime.now().uptimeNanoseconds - start)
        }
    }
    times.sort()
    print("# empty_task_group_workers=\(workers),median_ns_per_launch=\(times[times.count / 2])")
}

@main
private enum SlotLockProbe {
    static func main() async {
        let smoke = CommandLine.arguments.contains("--smoke")
        let composition = CommandLine.arguments.contains("--composition")
        let updates = smoke ? 4096 : 65536
        let samples = smoke ? 1 : 7
        let workers = smoke || composition ? [1, 4] : [1, 4, 16]
        print("# cpu_count=\(ProcessInfo.processInfo.activeProcessorCount),updates=\(updates),samples=\(samples)")
        print("# atomic cells: acquire-CAS/release-store; bitmap: acquire-OR/release-AND; relaxed read-spinning")
        print("route,value_stride,lock,lock_stride,workers,updates,median_ns_per_update,min_ns_per_update,max_ns_per_update,lock_bytes,min_peak_overlap,max_peak_overlap,implementation")
        for workerCount in workers {
            await measureScheduling(workers: workerCount, samples: samples)
            await measureUnlocked(updates: updates, workers: workerCount, samples: samples)
        }
        var configurations: [(route: Routing, valueStride: Int, workers: Int, padding: Int, kind: LockKind, implementation: Implementation)] = []
        for route in Routing.allCases {
            let valueStrides = route == .disjoint ? [128, 8] : [128]
            for valueStride in valueStrides {
                for workerCount in workers {
                    for padding in composition ? [0, 128] : [0, 64, 128] {
                        for implementation in composition ? Implementation.allCases : [.raw] {
                            for kind in LockKind.allCases {
                                configurations.append((route, valueStride, workerCount, padding, kind, implementation))
                            }
                        }
                    }
                }
            }
        }
        if CommandLine.arguments.contains("--reverse") {
            configurations.reverse()
        }
        for configuration in configurations {
            await measure(kind: configuration.kind, padding: configuration.padding, valueStride: configuration.valueStride,
                          route: configuration.route, updates: updates, workers: configuration.workers,
                          samples: samples, implementation: configuration.implementation)
        }
    }
}
