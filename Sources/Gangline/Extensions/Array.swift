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

public extension Array {
    /// Materialises a `Pull` into a row-major `Array` using the given backend.
    ///
    /// Owns storage across suspension and destroys exactly the initialised
    /// elements on failure. Producer errors are body failures; the backend's
    /// error policy determines the thrown type. All started work joins before
    /// this initialiser returns or throws.
    /// Nonthrowing execution (`B.Failure == Never`) needs no initialisation flags.
    /// An empty source returns an empty Array without launching the backend.
    /// Omit `context` to use ``AsynchronousBackend/defaultContext`` or pass an explicit
    /// context to select runtime backend state.
    /// See <doc:TerminalStorage> for allocation costs and choosing owned or
    /// borrowed materialisation, and <doc:GettingStarted> for a compiled example.
    @inlinable
    init<let Rank: Int, Failure: Error, B: Backend>(
        _ pull: Pull<Rank, Failure, Element>,
        using backend: B,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where B.BodyFailure == Failure {
        let shape = pull.shape
        let count = shape.size
        if count == 0 {
            self = []
            return
        }

        let elements = UnsafeMutableBufferPointer<Element>.allocate(capacity: count)
        defer {
            elements.deallocate()
        }

        if B.Failure.self == Never.self {
            try await pull.drain(initializing: elements, using: backend, with: context)
        } else {
            let initialized = UnsafeMutableBufferPointer<Bool>.allocate(capacity: count)
            initialized.initialize(repeating: false)
            defer {
                initialized.deinitialize()
                initialized.deallocate()
            }

            let flags = fill(shape: shape, repeating: true).setFailureType(to: Failure.self)
            let source = zip(pull, flags)
            let sink = contrazip(
                Push<Rank, Failure, Element>(shape: shape, initializing: elements),
                Push<Rank, Failure, Bool>(shape: shape, into: initialized)
            )
            do throws(B.Failure) {
                try await sink.drain(from: source, using: backend, with: context)
            } catch {
                for offset in 0 ..< count where initialized[offset] {
                    elements.baseAddress!.advanced(by: offset).deinitialize(count: 1)
                }
                throw error
            }
        }

        self = Array(unsafeUninitializedCapacity: count) { buffer, initializedCount in
            buffer.baseAddress!.moveInitialize(from: elements.baseAddress!, count: count)
            initializedCount = count
        }
    }

    /// Materialises directly into the Array's final storage using a synchronous backend.
    ///
    /// Fallible execution uses per-slot initialisation flags for partial-failure
    /// cleanup. There is no temporary element buffer or final move. Empty
    /// sources return without allocating flags or launching the backend.
    @inlinable
    init<let Rank: Int, Failure: Error, B: SynchronousBackend>(
        _ pull: Pull<Rank, Failure, Element>,
        using backend: B,
        with context: B.Context = B.defaultContext
    ) throws(B.Failure) where B.BodyFailure == Failure {
        let shape = pull.shape
        let count = shape.size
        if count == 0 {
            self = []
            return
        }

        let initialized = B.Failure.self == Never.self ? nil : UnsafeMutableBufferPointer<Bool>.allocate(capacity: count)
        initialized?.initialize(repeating: false)
        defer {
            initialized?.deinitialize()
            initialized?.deallocate()
        }

        // Keep the closure nonthrowing: Swift 6.2 erases Array rethrows to any Error.
        var failure: B.Failure?
        self = Array(unsafeUninitializedCapacity: count) { buffer, initializedCount in
            do throws(B.Failure) {
                if let initialized {
                    let flags = fill(shape: shape, repeating: true).setFailureType(to: Failure.self)
                    let source = zip(pull, flags)
                    let sink = contrazip(
                        Push<Rank, Failure, Element>(shape: shape, initializing: buffer),
                        Push<Rank, Failure, Bool>(shape: shape, into: initialized)
                    )
                    try sink.drain(from: source, using: backend, with: context)
                } else {
                    try pull.drain(initializing: buffer, using: backend, with: context)
                }
                initializedCount = count
            } catch {
                failure = error
                // The backend has joined. Array owns no elements yet, so destroy
                // exactly the completed slots before its empty allocation unwinds.
                if let initialized {
                    for offset in 0 ..< count where initialized[offset] {
                        buffer.baseAddress!.advanced(by: offset).deinitialize(count: 1)
                    }
                }
            }
        }
        if let failure {
            throw failure
        }
    }
}

public extension Array where Element: BitwiseCopyable {
    /// Materialises a bitwise-copyable source without an initialisation flag buffer.
    ///
    /// This overload still initialises scratch storage and moves every element
    /// into the Array. An empty source returns without launching the backend.
    @inlinable
    init<let Rank: Int, Failure: Error, B: Backend>(
        _ pull: Pull<Rank, Failure, Element>,
        using backend: B,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where B.BodyFailure == Failure {
        let count = pull.shape.size
        if count == 0 {
            self = []
            return
        }

        let elements = UnsafeMutableBufferPointer<Element>.allocate(capacity: count)
        defer {
            elements.deallocate()
        }

        try await pull.drain(initializing: elements, using: backend, with: context)

        self = Array(unsafeUninitializedCapacity: count) { buffer, initializedCount in
            buffer.baseAddress!.moveInitialize(from: elements.baseAddress!, count: count)
            initializedCount = count
        }
    }

    /// Materialises bitwise-copyable elements directly into final Array storage.
    ///
    /// Uses neither temporary element storage nor initialisation flags. Empty
    /// sources return without launching the backend.
    @inlinable
    @inline(__always) // Keep the producer graph visible through this allocation boundary on Swift 6.4.
    init<let Rank: Int, Failure: Error, B: SynchronousBackend>(
        _ pull: Pull<Rank, Failure, Element>,
        using backend: B,
        with context: B.Context = B.defaultContext
    ) throws(B.Failure) where B.BodyFailure == Failure {
        let count = pull.shape.size
        if count == 0 {
            self = []
            return
        }

        // Keep the closure nonthrowing: Swift 6.2 erases Array rethrows to any Error.
        var failure: B.Failure?
        self = Array(unsafeUninitializedCapacity: count) { buffer, initializedCount in
            do throws(B.Failure) {
                try pull.drain(initializing: buffer, using: backend, with: context)
                initializedCount = count
            } catch {
                failure = error
            }
        }
        if let failure {
            throw failure
        }
    }
}
