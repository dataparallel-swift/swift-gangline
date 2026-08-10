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

/// A lazy, fixed-rank source of values indexed by `Index<Rank>`.
///
/// A `Pull` represents an array as a shape plus a function from index to value:
///
/// ```swift
/// Pull<Rank, Failure, Element>
///     = Shape<Rank>
///     + (Index<Rank>) throws(Failure) -> Element
/// ```
///
/// Constructing a `Pull` does not compute or allocate an output array. The
/// producer function is called later by a terminal operation, and multiple calls
/// to the same index may recompute the value. This is the core fusion property:
/// lazy operations can compose producer functions and defer allocation until the
/// boundary where work is actually driven.
///
/// ```swift
/// let grid = Pull(shape: Shape<2>([2, 3])) { ix in
///     ix[0] * 10 + ix[1]
/// }
/// // Conceptually produces:
/// // [0, 1, 2,
/// //  10, 11, 12]
/// ```
///
/// Non-throwing sources infer `Failure == Never` from a non-throwing producer.
///
/// Throwing sources keep a typed failure channel so kernel bodies do not need
/// to allocate or erase errors:
///
/// ```swift
/// enum PixelError: Error { case missing }
///
/// let image = Shape<2>([1080, 1920])
/// let pixels = Pull<2, PixelError, Float>(shape: image) {
///     (ix: Index<2>) throws(PixelError) -> Float in
///     // Produce one pixel for `ix`, or throw `PixelError`.
///     0
/// }
/// ```
public struct Pull<let Rank: Int, Failure: Error, Element>: Sendable {
    /// The index domain of this source.
    public let shape: Shape<Rank>

    @usableFromInline
    let _produce: @Sendable (Index<Rank>) throws(Failure) -> Element

    /// Creates a source from an explicit shape and typed-throwing producer.
    ///
    /// The producer should be a pure indexed computation for data-parallel use:
    /// calls may happen in any order, and under a concurrent backend they may
    /// happen at the same time.
    @inlinable
    public init(shape: Shape<Rank>, produce: @Sendable @escaping (Index<Rank>) throws(Failure) -> Element) {
        self.shape = shape
        self._produce = produce
    }

    @inlinable
    init(_ shape: Shape<Rank>, from buffer: UnsafeBufferPointer<Element>) {
        precondition(
            buffer.count == shape.size,
            "Pull.init(shape:from:) requires buffer count (\(buffer.count)) " +
                "to equal shape element count (\(shape.size))"
        )
        let buffer = UncheckedSendable(buffer)
        self.shape = shape
        self._produce = { index in
            buffer.value[shape.linearize(index)]
        }
    }

    /// Creates a source that reads an initialized raw buffer in row-major order.
    ///
    /// The buffer must contain exactly `shape.size` initialized elements. The
    /// returned `Pull` captures its pointer but does not own or extend the
    /// lifetime of its storage. Keep the storage initialized and valid whenever
    /// the source may be evaluated, and do not let the source outlive it.
    ///
    /// Reads may happen concurrently and in any order. Do not mutate,
    /// deinitialize, or otherwise access the storage incompatibly while an
    /// operation may evaluate this source. The caller is responsible for any
    /// synchronization required by concurrent access.
    ///
    /// This overload preserves an explicitly chosen failure type even though
    /// buffer access cannot introduce that failure.
    @inlinable
    public init(shape: Shape<Rank>, from buffer: UnsafeBufferPointer<Element>) {
        self.init(shape, from: buffer)
    }

    /// Produces the value at `index`.
    ///
    /// This is the primitive used by lazy combinators to compose indexed
    /// computations without materializing intermediate storage. The index must
    /// be within ``shape``; this low-level operation does not perform a separate
    /// bounds check.
    @inlinable
    public func produce(at index: Index<Rank>) throws(Failure) -> Element {
        try _produce(index)
    }

    @inlinable
    func _drain<B: Backend>(
        into buffer: UnsafeMutableBufferPointer<Element>,
        using _: B.Type,
        with context: borrowing B.Context
    ) async throws(ExecutionError<Failure, B.Failure>) {
        precondition(
            buffer.count == shape.size,
            "drain(into:using:with:) requires buffer count (\(buffer.count)) " +
                "to equal source element count (\(shape.size))"
        )
        let buffer = UncheckedSendable(buffer)
        try await B.parallelFor(shape, with: context) { ix throws(Failure) in
            buffer.value[shape.linearize(ix)] = try produce(at: ix)
        }
    }

    @inlinable
    func _drain<B: Backend>(
        initializing buffer: UnsafeMutableBufferPointer<Element>,
        using _: B.Type,
        with context: borrowing B.Context
    ) async throws(ExecutionError<Failure, B.Failure>) {
        precondition(
            buffer.count == shape.size,
            "drain(initializing:using:with:) requires buffer count (\(buffer.count)) " +
                "to equal source element count (\(shape.size))"
        )
        let buffer = UncheckedSendable(buffer)
        try await B.parallelFor(shape, with: context) { ix throws(Failure) in
            let value = try produce(at: ix)
            buffer.value.initializeElement(at: shape.linearize(ix), to: value)
        }
    }

    /// Assigns every element of this source into an initialized raw buffer.
    ///
    /// This is a low-level terminal for callers that want direct control over
    /// storage. The buffer must contain exactly `shape.size` initialized
    /// elements, stored in row-major order. Its storage must remain valid and
    /// exclusively writable until this call returns or throws. Assignment is
    /// not initialization, even when `Element` is a primitive type; use
    /// ``drain(initializing:using:with:)`` for uninitialized storage.
    ///
    /// On success, every element has been assigned exactly once. On failure,
    /// some elements may already have been assigned and others may be
    /// unchanged. Because the buffer was already initialized, normal buffer
    /// cleanup remains valid after failure.
    ///
    /// A producer failure is returned as ``ExecutionError/body(_:)`` and a
    /// backend failure as ``ExecutionError/backend(_:)``. Constrained overloads
    /// remove an impossible side of this sum when either failure type is
    /// `Never`. Omit `context` to use ``Backend/defaultContext`` or pass an
    /// explicit context to select runtime backend state.
    @inlinable
    public func drain<B: Backend>(
        into buffer: UnsafeMutableBufferPointer<Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(ExecutionError<Failure, B.Failure>) {
        try await _drain(into: buffer, using: B.self, with: context)
    }

    /// Assigns every element using a backend that cannot fail independently.
    ///
    /// Specialisation of ``drain(into:using:with:)-220jb``.
    @inlinable
    public func drain<B: Backend>(
        into buffer: UnsafeMutableBufferPointer<Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(Failure) where B.Failure == Never {
        try await _rethrowBody { () async throws(ExecutionError<Failure, Never>) in
            try await _drain(into: buffer, using: B.self, with: context)
        }
    }

    /// Assigns every element from a source that cannot fail using a potentially
    /// failing backend.
    ///
    /// Specialisation of ``drain(into:using:with:)-220jb``.
    @inlinable
    public func drain<B: Backend>(
        into buffer: UnsafeMutableBufferPointer<Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where Failure == Never {
        try await _rethrowBackend { () async throws(ExecutionError<Never, B.Failure>) in
            try await _drain(into: buffer, using: B.self, with: context)
        }
    }

    /// Assigns every element when neither the source nor backend can fail.
    ///
    /// Specialisation of ``drain(into:using:with:)-220jb``.
    @inlinable
    public func drain<B: Backend>(
        into buffer: UnsafeMutableBufferPointer<Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async where Failure == Never, B.Failure == Never {
        await _rethrowNever { () async throws(ExecutionError<Never, Never>) in
            try await _drain(into: buffer, using: B.self, with: context)
        }
    }

    /// Initializes every element of an uninitialized raw buffer from this source.
    ///
    /// This is a low-level terminal for one-shot materialization. The buffer must
    /// have capacity for exactly `shape.size` uninitialized elements, stored in
    /// row-major order. Its storage must remain valid and exclusively writable
    /// until this call returns or throws.
    ///
    /// On success, every element has been initialized exactly once. On failure,
    /// an unspecified subset may have been initialized. The whole buffer must
    /// not be read as initialized after failure. Storage containing nontrivial
    /// elements must track and destroy exactly those initialized elements
    /// before deallocation; this operation does not provide that tracking.
    /// Storage containing `BitwiseCopyable` elements may be discarded without
    /// element destruction.
    ///
    /// A producer failure is returned as ``ExecutionError/body(_:)`` and a
    /// backend failure as ``ExecutionError/backend(_:)``. Constrained overloads
    /// remove an impossible side of this sum when either failure type is
    /// `Never`. Omit `context` to use ``Backend/defaultContext`` or pass an
    /// explicit context to select runtime backend state.
    @inlinable
    public func drain<B: Backend>(
        initializing buffer: UnsafeMutableBufferPointer<Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(ExecutionError<Failure, B.Failure>) {
        try await _drain(initializing: buffer, using: B.self, with: context)
    }

    /// Initializes every element using a backend that cannot fail independently.
    ///
    /// Specialisation of ``drain(initializing:using:with:)-96abz``.
    @inlinable
    public func drain<B: Backend>(
        initializing buffer: UnsafeMutableBufferPointer<Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(Failure) where B.Failure == Never {
        try await _rethrowBody { () async throws(ExecutionError<Failure, Never>) in
            try await _drain(initializing: buffer, using: B.self, with: context)
        }
    }

    /// Initializes every element from a source that cannot fail.
    ///
    /// Specialisation of ``drain(initializing:using:with:)-96abz``.
    @inlinable
    public func drain<B: Backend>(
        initializing buffer: UnsafeMutableBufferPointer<Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where Failure == Never {
        try await _rethrowBackend { () async throws(ExecutionError<Never, B.Failure>) in
            try await _drain(initializing: buffer, using: B.self, with: context)
        }
    }

    /// Initializes every element when neither the source nor backend can fail.
    ///
    /// Specialisation of ``drain(initializing:using:with:)-96abz``.
    @inlinable
    public func drain<B: Backend>(
        initializing buffer: UnsafeMutableBufferPointer<Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async where Failure == Never, B.Failure == Never {
        await _rethrowNever { () async throws(ExecutionError<Never, Never>) in
            try await _drain(initializing: buffer, using: B.self, with: context)
        }
    }
}

public extension Pull where Failure == Never {
    /// Creates a non-throwing source from an explicit shape and producer.
    ///
    /// Specialisation of ``init(shape:produce:)-5obwe``.
    @inlinable
    init(shape: Shape<Rank>, produce: @Sendable @escaping (Index<Rank>) -> Element) {
        self.shape = shape
        self._produce = produce
    }

    /// Creates a non-throwing source that reads an initialized raw buffer.
    ///
    /// This overload lets the common non-throwing case infer `Failure == Never`.
    /// The buffer count, lifetime, and concurrent-access requirements are the
    /// same as the explicitly typed `init(shape:from:)` overload.
    @inlinable
    init(shape: Shape<Rank>, from buffer: UnsafeBufferPointer<Element>) {
        self.init(shape, from: buffer)
    }
}

/// The rank-1 buffer overloads are intentionally duplicated: the unconstrained
/// version preserves an explicitly chosen failure type, while the
/// `Failure == Never` version lets a simple buffer source infer cleanly.
public extension Pull where Rank == 1 {
    @inlinable
    internal init(_from buffer: UnsafeBufferPointer<Element>) {
        let buffer = UncheckedSendable(buffer)
        self.shape = Shape([buffer.value.count])
        self._produce = { index in
            buffer.value[index[0]]
        }
    }

    /// Creates a one-dimensional source that reads an initialized raw buffer.
    ///
    /// This overload preserves an explicitly chosen failure type. The returned
    /// source does not own the storage; its lifetime and concurrent-access
    /// requirements are the same as the shaped `init(shape:from:)` overload.
    @inlinable
    init(from buffer: UnsafeBufferPointer<Element>) {
        self.init(_from: buffer)
    }
}

public extension Pull where Rank == 1, Failure == Never {
    /// Creates a one-dimensional non-throwing source from an initialized raw
    /// buffer.
    ///
    /// This overload lets the common non-throwing case infer `Failure == Never`.
    /// The source does not own or extend the lifetime of the buffer storage.
    @inlinable
    init(from buffer: UnsafeBufferPointer<Element>) {
        self.init(_from: buffer)
    }
}
