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

import GanglineCore

/// Indexed synchronous critical sections over a stable logical key space.
///
/// Copies must share synchronisation state. For equal slots, scopes must not
/// overlap, and release must make protected writes visible to the next holder.
/// Different slots may share a physical lock. Capacity and key mapping must
/// remain stable during use. Conformers must be safe for concurrent calls.
///
/// No fairness, reentrancy, contender order or cancellation behaviour is implied.
/// Aliases of protected storage must use the same table and consistent keys;
/// the table does not establish that mapping or protect accesses bypassing it.
/// See <doc:SynchronizedUpdates> for composition and CPU layout guidance.
public protocol LockTable: Sendable {
    /// The number of logical slots, not necessarily the physical lock count.
    var slotCount: Int { get }

    /// Acquires the slot, invokes `body` once, then releases before returning
    /// or propagating the body's typed failure.
    ///
    /// `body` executes synchronously in the calling execution context. It does
    /// not suspend, escape or need to be `Sendable`. Acquisition may retry, but
    /// the body must not be retried. Acquisition and release introduce no
    /// failures of their own. A returned reference does not make later
    /// unlocked access safe. The slot must be in `0..<slotCount`; implementations
    /// need not check this on each acquisition.
    func withLock<Result: ~Copyable, Failure: Error>(
        at slot: Int,
        _ body: () throws(Failure) -> Result
    ) throws(Failure) -> Result
}

public extension Push {
    /// Protects the complete wrapped consumption with a destination-slot lock.
    ///
    /// Valid coordinates map to row-major slots. The table must cover the sink's
    /// shape; this is checked at construction. Copies retain the same table and
    /// wrapped endpoint. No locks or data buffers are allocated by the adapter.
    ///
    /// Wrap the destination before routing contributions into it. Wrapping a
    /// scatter instead locks contribution coordinates, not its destinations.
    /// Only effects inside the wrapped consumption are protected, not an outer
    /// source, transformation or alias. Aliased views need consistent lock keys.
    /// A throwing consumption releases its lock without rolling back effects.
    /// See <doc:SynchronizedUpdates> for examples and concurrency obligations.
    @inlinable
    func synchronized(using locks: some LockTable) -> Self {
        precondition(locks.slotCount >= shape.size, "synchronised sink requires a lock for every logical slot")
        return Self(shape: shape) { index, element throws(Failure) in
            // consume requires valid coordinates. Construction establishes
            // capacity, so no per-consumption bounds validation is needed.
            var slot = 0
            for axis in 0 ..< Rank {
                slot = slot &* shape.extent[axis] &+ index[axis]
            }
            try locks.withLock(at: slot) { () throws(Failure) in
                try consume(element, at: index)
            }
        }
    }
}
