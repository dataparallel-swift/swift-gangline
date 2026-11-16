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

/// Paired reads and replacing writes over the same initialized logical storage.
///
/// Copies share the endpoints; they do not copy storage or establish exclusive
/// access. `Sendable` permits transferring the endpoints, not arbitrary
/// concurrent access to their storage or mutable objects referenced by elements.
/// Retaining an owner preserves lifetime, not thread safety or exclusive access.
/// See <doc:TerminalStorage> for ownership and concurrent-access responsibilities.
public struct MutableStorageView<let Rank: Int, Element>: Sendable {
    /// Reads the current contents, not a snapshot.
    public let source: Pull<Rank, Never, Element>

    /// Replaces an initialized element at the corresponding source index.
    public let sink: Push<Rank, Never, Element>

    /// Pairs endpoints with identical shapes and matching storage mappings.
    ///
    /// Shape equality is checked. The caller must ensure that both endpoints
    /// address the same initialized logical storage: a completed write at an
    /// index must be visible to a subsequent read at that index. Endpoint
    /// factories supply ownership; this initializer does not extend borrowed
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

    /// The common index domain of both endpoints.
    @inlinable
    public var shape: Shape<Rank> {
        source.shape
    }
}
