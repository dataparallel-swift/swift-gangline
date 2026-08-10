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
    @inlinable
    internal static func _materialize<let Rank: Int, Failure: Error, B: Backend>(
        _ pull: Pull<Rank, Failure, Element>,
        using _: B.Type,
        with context: B.Context
    ) async throws(ExecutionError<Failure, B.Failure>) -> [Element] {
        let shape = pull.shape
        let count = shape.size
        if count == 0 {
            return []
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
        try await sink.drain(from: source, using: B.self, with: context)

        let result = Array(unsafeUninitializedCapacity: count) { buffer, initializedCount in
            buffer.baseAddress!.moveInitialize(from: elements.baseAddress!, count: count)
            initializedCount = count
        }
        elementsWereMoved = true
        return result
    }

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
    /// Omit `context` to use ``Backend/defaultContext`` or pass an explicit
    /// context to select runtime backend state.
    ///
    /// ```swift
    /// let pull = Pull(shape: Shape<2>([2, 3])) { ix in
    ///     ix[0] * 10 + ix[1]
    /// }
    /// let values = await Array(pull, using: Seq.self)
    /// // values == [0, 1, 2, 10, 11, 12]
    /// ```
    @inlinable
    init<let Rank: Int, Failure: Error, B: Backend>(
        _ pull: Pull<Rank, Failure, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(ExecutionError<Failure, B.Failure>) {
        self = try await Self._materialize(pull, using: B.self, with: context)
    }

    /// Materializes a source using a backend that cannot fail independently.
    @inlinable
    init<let Rank: Int, Failure: Error, B: Backend>(
        _ pull: Pull<Rank, Failure, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(Failure) where B.Failure == Never {
        self = try await _rethrowBody { () async throws(ExecutionError<Failure, Never>) in
            try await Self._materialize(pull, using: B.self, with: context)
        }
    }

    /// Materializes a nonthrowing source using a potentially failing backend.
    @inlinable
    init<let Rank: Int, B: Backend>(
        _ pull: Pull<Rank, Never, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) {
        self = try await _rethrowBackend { () async throws(ExecutionError<Never, B.Failure>) in
            try await Self._materialize(pull, using: B.self, with: context)
        }
    }

    /// Materializes a nonthrowing source using a nonthrowing backend.
    @inlinable
    init<let Rank: Int, B: Backend>(
        _ pull: Pull<Rank, Never, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async where B.Failure == Never {
        self = await _rethrowNever { () async throws(ExecutionError<Never, Never>) in
            try await Self._materialize(pull, using: B.self, with: context)
        }
    }
}

public extension Array where Element: BitwiseCopyable {
    @inlinable
    internal static func _materializeBitwiseCopyable<let Rank: Int, Failure: Error, B: Backend>(
        _ pull: Pull<Rank, Failure, Element>,
        using _: B.Type,
        with context: B.Context
    ) async throws(ExecutionError<Failure, B.Failure>) -> [Element] {
        let count = pull.shape.size
        if count == 0 {
            return []
        }

        let elements = UnsafeMutableBufferPointer<Element>.allocate(capacity: count)
        defer {
            elements.deallocate()
        }

        try await pull.drain(initializing: elements, using: B.self, with: context)

        return Array(unsafeUninitializedCapacity: count) { buffer, initializedCount in
            buffer.baseAddress!.moveInitialize(from: elements.baseAddress!, count: count)
            initializedCount = count
        }
    }

    /// Materializes a bitwise-copyable source without an initialization flag buffer.
    ///
    /// This overload still initializes scratch storage and moves every element
    /// into the Array. An empty source returns without launching the backend.
    @inlinable
    init<let Rank: Int, Failure: Error, B: Backend>(
        _ pull: Pull<Rank, Failure, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(ExecutionError<Failure, B.Failure>) {
        self = try await Self._materializeBitwiseCopyable(pull, using: B.self, with: context)
    }

    /// Materializes a bitwise-copyable source using a backend that cannot fail.
    @inlinable
    init<let Rank: Int, Failure: Error, B: Backend>(
        _ pull: Pull<Rank, Failure, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(Failure) where B.Failure == Never {
        self = try await _rethrowBody { () async throws(ExecutionError<Failure, Never>) in
            try await Self._materializeBitwiseCopyable(pull, using: B.self, with: context)
        }
    }

    /// Materializes a nonthrowing bitwise-copyable source using a fallible backend.
    @inlinable
    init<let Rank: Int, B: Backend>(
        _ pull: Pull<Rank, Never, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) {
        self = try await _rethrowBackend { () async throws(ExecutionError<Never, B.Failure>) in
            try await Self._materializeBitwiseCopyable(pull, using: B.self, with: context)
        }
    }

    /// Materializes a nonthrowing bitwise-copyable source using a nonthrowing backend.
    @inlinable
    init<let Rank: Int, B: Backend>(
        _ pull: Pull<Rank, Never, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async where B.Failure == Never {
        self = await _rethrowNever { () async throws(ExecutionError<Never, Never>) in
            try await Self._materializeBitwiseCopyable(pull, using: B.self, with: context)
        }
    }
}
