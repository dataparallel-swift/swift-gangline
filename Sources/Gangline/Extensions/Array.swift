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
    /// Materializes a `Pull` into a row-major `Array` using the given backend.
    ///
    /// This is the ergonomic materialization path. It owns temporary storage
    /// across the `await`, so callers do not have to manage raw buffer lifetimes.
    /// The lower-level buffer terminals remain the escape hatch for callers that
    /// need direct control over storage.
    ///
    /// Elements are initialized into scratch storage before a parallel per-slot
    /// flag is set. On failure, those flags identify exactly which elements must
    /// be destroyed. On success, the elements are moved into the Array's storage.
    /// When `Element` is `BitwiseCopyable`, a constrained overload omits the flag
    /// buffer because partially initialized scratch storage needs no destruction.
    /// This entails one scratch allocation and one full move into the Array; use
    /// a raw-buffer terminal when avoiding that storage and move is important.
    /// An empty source returns an empty Array without launching the backend.
    /// Omit `context` to use ``AsynchronousBackend/defaultContext`` or pass an explicit
    /// context to select runtime backend state.
    ///
    /// ```swift
    /// let pull = Pull(shape: Shape<2>([2, 3])) { ix in
    ///     ix[0] * 10 + ix[1]
    /// }
    /// let values = Array(pull, using: .sequential())
    /// // values == [0, 1, 2, 10, 11, 12]
    /// ```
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
        let initialized = UnsafeMutableBufferPointer<Bool>.allocate(capacity: count)
        initialized.initialize(repeating: false)
        var elementsWereMoved = false
        defer {
            if !elementsWereMoved {
                for offset in 0 ..< count where initialized[offset] {
                    elements.baseAddress!.advanced(by: offset).deinitialize(count: 1)
                }
            }
            elements.deallocate()
            initialized.deinitialize()
            initialized.deallocate()
        }

        let flags = fill(shape: shape, repeating: true).setFailureType(to: Failure.self)
        let source = zip(pull, flags)
        let sink = contrazip(
            Push<Rank, Failure, Element>(shape: shape, initializing: elements),
            Push<Rank, Failure, Bool>(shape: shape, into: initialized)
        )
        try await sink.drain(from: source, using: backend, with: context)

        let result = Array(unsafeUninitializedCapacity: count) { buffer, initializedCount in
            buffer.baseAddress!.moveInitialize(from: elements.baseAddress!, count: count)
            initializedCount = count
        }
        elementsWereMoved = true
        self = result
    }

    /// Synchronous execution using the selected backend.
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

        let elements = UnsafeMutableBufferPointer<Element>.allocate(capacity: count)
        let initialized = UnsafeMutableBufferPointer<Bool>.allocate(capacity: count)
        initialized.initialize(repeating: false)
        var elementsWereMoved = false
        defer {
            if !elementsWereMoved {
                for offset in 0 ..< count where initialized[offset] {
                    elements.baseAddress!.advanced(by: offset).deinitialize(count: 1)
                }
            }
            elements.deallocate()
            initialized.deinitialize()
            initialized.deallocate()
        }

        let flags = fill(shape: shape, repeating: true).setFailureType(to: Failure.self)
        let source = zip(pull, flags)
        let sink = contrazip(
            Push<Rank, Failure, Element>(shape: shape, initializing: elements),
            Push<Rank, Failure, Bool>(shape: shape, into: initialized)
        )
        try sink.drain(from: source, using: backend, with: context)

        let result = Array(unsafeUninitializedCapacity: count) { buffer, initializedCount in
            buffer.baseAddress!.moveInitialize(from: elements.baseAddress!, count: count)
            initializedCount = count
        }
        elementsWereMoved = true
        self = result
    }
}

public extension Array where Element: BitwiseCopyable {
    /// Materializes a bitwise-copyable source without an initialization flag buffer.
    ///
    /// This overload still initializes scratch storage and moves every element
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

    /// Synchronous execution using the selected backend.
    @inlinable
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

        let elements = UnsafeMutableBufferPointer<Element>.allocate(capacity: count)
        defer {
            elements.deallocate()
        }

        try pull.drain(initializing: elements, using: backend, with: context)

        self = Array(unsafeUninitializedCapacity: count) { buffer, initializedCount in
            buffer.baseAddress!.moveInitialize(from: elements.baseAddress!, count: count)
            initializedCount = count
        }
    }
}
