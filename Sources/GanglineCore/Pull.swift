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
/// let grid = Pull(shape: Shape(2, 3)) { ix in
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
/// let image = Shape(1080, 1920)
/// let pixels = Pull<2, PixelError, Float>(shape: image) {
///     (ix: Index<2>) throws(PixelError) -> Float in
///     // Produce one pixel for `ix`, or throw `PixelError`.
///     0
/// }
/// ```
///
/// `Sendable` describes the source's captured producer, not its `Element` type
/// or ownership of values it returns. Borrowed storage still requires
/// caller-managed lifetime; mutable state reachable through elements requires
/// compatible access across all evaluations.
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

    /// Creates a source that reads an initialised raw buffer in row-major order.
    ///
    /// The buffer must contain exactly `shape.size` initialised elements. The
    /// returned `Pull` captures its pointer but does not own or extend the
    /// lifetime of its storage. Keep the storage initialised and valid whenever
    /// the source may be evaluated, and do not let the source outlive it.
    ///
    /// Reads may happen concurrently and in any order. Do not mutate,
    /// deinitialise, or otherwise access the storage incompatibly while an
    /// operation may evaluate this source. The caller is responsible for any
    /// synchronisation required by concurrent access, including access to mutable
    /// objects referenced by elements. Distinct slots can hold the same object;
    /// reading a reference does not copy its object or transfer exclusive ownership.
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
    /// computations without materialising intermediate storage. The index must
    /// be within ``shape``; this low-level operation does not perform a separate
    /// bounds check.
    @inlinable
    public func produce(at index: Index<Rank>) throws(Failure) -> Element {
        try _produce(index)
    }

    /// Assigns every element of this source into an initialised raw buffer.
    ///
    /// This is a low-level terminal for callers that want direct control over
    /// storage. The buffer must contain exactly `shape.size` initialised
    /// elements, stored in row-major order. Its storage must remain valid and
    /// exclusively writable until this call returns or throws. Assignment is
    /// not initialisation, even when `Element` is a primitive type; use
    /// ``drain(initializing:using:with:)`` for uninitialised storage.
    ///
    /// On success, every element has been assigned exactly once. On failure,
    /// some elements may already have been assigned and others may be
    /// unchanged. Because the buffer was already initialised, normal buffer
    /// cleanup remains valid after failure.
    /// The raw buffer does not enforce isolation of mutable objects referenced
    /// by elements; prevent conflicting accesses through other aliases.
    ///
    /// Producer errors are body failures. The backend's error policy reports
    /// direct errors or an ``ExecutionError`` preserving their origin.
    /// Omit `context` to use ``AsynchronousBackend/defaultContext`` or pass an
    /// explicit context to select runtime backend state.
    @inlinable
    public func drain<B: Backend>(
        into buffer: UnsafeMutableBufferPointer<Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where B.BodyFailure == Failure {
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

    /// Synchronous execution using the selected backend.
    ///
    /// Shares the storage and failure contract of ``drain(into:using:with:)-4z281``.
    @inlinable
    public func drain<B: SynchronousBackend>(
        into buffer: UnsafeMutableBufferPointer<Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) throws(B.Failure) where B.BodyFailure == Failure {
        precondition(
            buffer.count == shape.size,
            "drain(into:using:with:) requires buffer count (\(buffer.count)) " +
                "to equal source element count (\(shape.size))"
        )
        let buffer = UncheckedSendable(buffer)
        try B.parallelFor(shape, with: context) { ix throws(Failure) in
            buffer.value[shape.linearize(ix)] = try produce(at: ix)
        }
    }

    /// Initialises every element of an uninitialised raw buffer from this source.
    ///
    /// This is a low-level terminal for one-shot materialisation. The buffer must
    /// have capacity for exactly `shape.size` uninitialised elements, stored in
    /// row-major order. Its storage must remain valid and exclusively writable
    /// until this call returns or throws.
    ///
    /// On success, every element has been initialised exactly once. On failure,
    /// an unspecified subset may have been initialised. The whole buffer must
    /// not be read as initialised after failure. Storage containing nontrivial
    /// elements must track and destroy exactly those initialised elements
    /// before deallocation; this operation does not provide that tracking.
    /// Storage containing `BitwiseCopyable` elements may be discarded without
    /// element destruction.
    /// Distinct destination slots do not establish exclusive ownership of any
    /// mutable objects referenced by the produced elements.
    ///
    /// Producer errors are body failures. The backend's error policy reports
    /// direct errors or an ``ExecutionError`` preserving their origin.
    /// Omit `context` to use ``AsynchronousBackend/defaultContext`` or pass an
    /// explicit context to select runtime backend state.
    @inlinable
    public func drain<B: Backend>(
        initializing buffer: UnsafeMutableBufferPointer<Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where B.BodyFailure == Failure {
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

    /// Synchronous execution using the selected backend.
    ///
    /// Shares the storage and failure contract of ``drain(initializing:using:with:)-38f9x``.
    @inlinable
    public func drain<B: SynchronousBackend>(
        initializing buffer: UnsafeMutableBufferPointer<Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) throws(B.Failure) where B.BodyFailure == Failure {
        precondition(
            buffer.count == shape.size,
            "drain(initializing:using:with:) requires buffer count (\(buffer.count)) " +
                "to equal source element count (\(shape.size))"
        )
        let buffer = UncheckedSendable(buffer)
        try B.parallelFor(shape, with: context) { ix throws(Failure) in
            let value = try produce(at: ix)
            buffer.value.initializeElement(at: shape.linearize(ix), to: value)
        }
    }
}

public extension Pull where Failure == Never {
    /// Creates a non-throwing source from an explicit shape and producer.
    ///
    /// Specialisation of ``init(shape:produce:)-3k0bh``.
    @inlinable
    init(shape: Shape<Rank>, produce: @Sendable @escaping (Index<Rank>) -> Element) {
        self.shape = shape
        self._produce = produce
    }

    /// Creates a non-throwing source that reads an initialised raw buffer.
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
        self.shape = Shape(buffer.value.count)
        self._produce = { index in
            buffer.value[index[0]]
        }
    }

    /// Creates a one-dimensional source that reads an initialised raw buffer.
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
    /// Creates a one-dimensional non-throwing source from an initialised raw
    /// buffer.
    ///
    /// This overload lets the common non-throwing case infer `Failure == Never`.
    /// The source does not own or extend the lifetime of the buffer storage.
    /// It has the same concurrent-access requirements as `init(shape:from:)`.
    @inlinable
    init(from buffer: UnsafeBufferPointer<Element>) {
        self.init(_from: buffer)
    }
}
