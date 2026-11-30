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

/// Paired reads and replacing writes over the same initialised logical storage.
///
/// Copies share the endpoints; they do not copy storage or establish exclusive
/// access. `Sendable` permits transferring the endpoints, not arbitrary
/// concurrent access to their storage or mutable objects referenced by elements.
/// Retaining an owner preserves lifetime, not thread safety or exclusive access.
/// See <doc:TerminalStorage> for ownership and concurrent-access responsibilities.
public struct MutableStorageView<let Rank: Int, Element>: Sendable {
    /// Reads the current contents, not a snapshot.
    public let source: Pull<Rank, Never, Element>

    /// Replaces an initialised element at the corresponding source index.
    public let sink: Push<Rank, Never, Element>

    /// Pairs endpoints with identical shapes and matching storage mappings.
    ///
    /// Shape equality is checked. The caller must ensure that both endpoints
    /// address the same initialised logical storage: a completed write at an
    /// index must be visible to a subsequent read at that index. Endpoint
    /// factories supply ownership; this initialiser does not extend borrowed
    /// storage lifetimes or verify storage identity.
    @inlinable
    public init(
        source: Pull<Rank, Never, Element>,
        sink: Push<Rank, Never, Element>
    ) {
        precondition(
            source.shape == sink.shape,
            "mutable storage view requires identical source and sink shapes " +
                "(source: \(source.shape), sink: \(sink.shape))"
        )
        self.source = source
        self.sink = sink
    }

    /// Views an initialised mutable buffer with the given shape.
    ///
    /// The buffer count must equal `shape.size`. Both endpoints use the same
    /// row-major mapping. The view borrows storage without extending its
    /// lifetime or providing exclusive access; see <doc:TerminalStorage>.
    @inlinable
    @inline(__always) // Keep both endpoint closures visible to the draining caller.
    public init(shape: Shape<Rank>, buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(
            source: Pull(shape: shape, from: UnsafeBufferPointer(buffer)),
            sink: Push(shape: shape, into: buffer)
        )
    }

    /// The common index domain of both endpoints.
    @inlinable
    public var shape: Shape<Rank> {
        source.shape
    }
}

public extension MutableStorageView where Rank == 1 {
    /// Views an initialised mutable buffer as a vector of `buffer.count` elements.
    ///
    /// The view shares the buffer without extending its lifetime or providing
    /// exclusive access; see <doc:TerminalStorage>.
    @inlinable
    @inline(__always) // Keep both endpoint closures visible to the draining caller.
    init(_ buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(source: Pull(from: UnsafeBufferPointer(buffer)), sink: Push(into: buffer))
    }
}

public extension Push {
    /// Creates a sink that combines each incoming value with current storage.
    ///
    /// The sink has `storage.shape`. Each consumption reads that destination
    /// once, calls `combining(current, incoming)`, then replaces the stored
    /// element. The stored and incoming types may differ. Construction is lazy
    /// and preserves the storage endpoints' ownership and lifetime behaviour.
    ///
    /// If `combining` throws, that consumption performs no replacement write;
    /// earlier updates and side effects of the combiner are not rolled back.
    /// In particular, reading a reference does not copy its referenced object.
    ///
    /// Updates are not atomic. Conflicting accesses require synchronisation or
    /// an execution order that prevents overlap. Disjoint updates may execute
    /// concurrently; repeated destinations may be updated with ordered serial
    /// execution. No associativity or commutativity is required in that case.
    /// Wrap with ``Push/synchronized(using:)`` before scatter routing when
    /// concurrent destinations may repeat; see <doc:SynchronizedUpdates>.
    /// See <doc:TerminalStorage> for storage and concurrent-access obligations.
    @inlinable
    init<Stored>(
        into storage: MutableStorageView<Rank, Stored>,
        combining: @Sendable @escaping (Stored, Element) throws(Failure) -> Stored
    ) {
        self.init(shape: storage.shape) { index, incoming throws(Failure) in
            let current = storage.source.produce(at: index)
            let updated = try combining(current, incoming)
            storage.sink.consume(updated, at: index)
        }
    }
}
