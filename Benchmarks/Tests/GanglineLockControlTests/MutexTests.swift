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
import Synchronization
import Testing

private final class MutexTable: LockTable, Sendable {
    private let lock = Mutex(0)
    let slotCount = 1

    func withLock<Result: ~Copyable, E: Error>(at _: Int, _ body: () throws(E) -> Result) throws(E) -> Result {
        try lock.withLock { _ throws(E) in try body() }
    }
}

/// Kept in the isolated probe package until the upstream runtime is qualified.
/// Root tests use atomic providers and a pthread control, without exclusions.
struct StandardMutexSubstitutionTests {
    #if os(Linux) && GANGLINE_LOCK_PROBE_TSAN
        @Test(.disabled("Linux Mutex TSan false positives: swiftlang/swift#94511"))
    #else
        @Test
    #endif
    func repeatedDestinations() async {
        let values = UnsafeMutableBufferPointer<Int>.allocate(capacity: 1)
        values.initialize(repeating: 0)
        defer {
            values.deinitialize()
            values.deallocate()
        }
        let view = MutableStorageView(source: Pull(from: UnsafeBufferPointer(values)), sink: Push(into: values))
        let updating = Push(into: view, combining: +).synchronized(using: MutexTable())
        let contributions = fill(shape: Shape(4096), repeating: (Index(0), 1))
        await scatter(into: updating, shape: contributions.shape).drain(from: contributions, using: .parallel())
        #expect(values[0] == 4096)
    }
}
