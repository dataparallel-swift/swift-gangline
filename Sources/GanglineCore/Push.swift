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

/// A lazy, fixed-rank sink of values indexed by `Index<Rank>`.
///
/// A `Push` represents the write side of an array-shaped computation as a shape
/// plus a function that consumes one indexed value:
///
/// ```swift
/// Push<Rank, Failure, Element>
///     = Shape<Rank>
///     + (Index<Rank>, Element) throws(Failure) -> Void
/// ```
///
/// Constructing a `Push` only describes where values should go. No source is
/// read and no work runs until a terminal drives values into the sink. This is
/// the dual of `Pull`: `Pull` produces indexed values, while `Push` consumes
/// indexed values.
///
/// A sink can enforce typed failures without erasing errors:
///
/// ```swift
/// enum ValidationError: Error { case negative }
///
/// let shape = Shape<1>([4])
/// let nonnegative = Push<1, ValidationError, Int>(shape: shape) {
///     (ix: Index<1>, value: Int) throws(ValidationError) -> Void in
///     if value < 0 { throw .negative }
/// }
/// ```
///
/// Non-throwing sinks infer `Failure == Never`:
///
/// ```swift
/// let ignore = Push(shape: Shape<1>([3])) { (_: Index<1>, _: Int) in }
/// // ignore is Push<1, Never, Int>
/// ```
public struct Push<let Rank: Int, Failure: Error, Element>: Sendable {
    /// The index domain accepted by this sink.
    public let shape: Shape<Rank>

    @usableFromInline
    let _consume: @Sendable (Index<Rank>, Element) throws(Failure) -> Void

    /// Creates a sink from an explicit shape and typed-throwing consumer.
    ///
    /// The consumer should be safe for data-parallel execution: calls may happen
    /// in any order, and under a concurrent backend they may happen at the same
    /// time. In practice, each index should write to disjoint state or perform an
    /// otherwise backend-safe effect.
    @inlinable
    public init(shape: Shape<Rank>, consume: @Sendable @escaping (Index<Rank>, Element) throws(Failure) -> Void) {
        self.shape = shape
        self._consume = consume
    }

    @inlinable
    init(_ shape: Shape<Rank>, into buffer: UnsafeMutableBufferPointer<Element>) {
        precondition(
            buffer.count == shape.size,
            "Push.init(shape:into:) requires buffer count (\(buffer.count)) " +
                "to equal shape element count (\(shape.size))"
        )
        let buffer = UncheckedSendable(buffer)
        self.shape = shape
        self._consume = { ix, value in
            buffer.value[shape.linearize(ix)] = value
        }
    }

    @inlinable
    init(_ shape: Shape<Rank>, initializing buffer: UnsafeMutableBufferPointer<Element>) {
        precondition(
            buffer.count == shape.size,
            "Push.init(shape:initializing:) requires buffer count (\(buffer.count)) " +
                "to equal shape element count (\(shape.size))"
        )
        let buffer = UncheckedSendable(buffer)
        self.shape = shape
        self._consume = { ix, value in
            buffer.value.initializeElement(at: shape.linearize(ix), to: value)
        }
    }

    /// Creates a sink that assigns into an initialized raw buffer.
    ///
    /// The buffer must contain exactly `shape.size` initialized elements, stored
    /// in row-major order. The returned `Push` captures the buffer pointer: do
    /// not let the sink outlive the buffer, and do not access the buffer by any
    /// other path while this sink is being drained. Assignment is not
    /// initialization, even when `Element` is a primitive type; use
    /// `init(shape:initializing:)` for uninitialized storage.
    ///
    /// If draining through this sink throws, some elements may already have been
    /// assigned and others may be unchanged. Because the buffer was already
    /// initialized, normal buffer cleanup remains valid after failure.
    @inlinable
    public init(shape: Shape<Rank>, into buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(shape, into: buffer)
    }

    /// Creates a sink that initializes an uninitialized raw buffer.
    ///
    /// The buffer must have capacity for exactly `shape.size` uninitialized
    /// elements, stored in row-major order. The returned `Push` captures the
    /// buffer pointer: do not let the sink outlive the buffer, and do not access
    /// the buffer by any other path while this sink is being drained.
    ///
    /// On a successful drain, every element has been initialized exactly once.
    /// If the source, sink, or backend throws, an unspecified subset may have
    /// been initialized. The whole buffer must not be read as initialized after
    /// failure. Nontrivial elements require external initialization tracking for
    /// correct destruction; `BitwiseCopyable` storage can be discarded without
    /// element destruction.
    @inlinable
    public init(shape: Shape<Rank>, initializing buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(shape, initializing: buffer)
    }

    /// Consumes `element` at `index`.
    ///
    /// This is the primitive used by lazy combinators to compose indexed sinks
    /// without driving them. The index must be within ``shape``; this low-level
    /// operation does not perform a separate bounds check. Calling it more than
    /// once for the same index is only valid when the underlying sink permits it.
    @inlinable
    public func consume(_ element: Element, at index: Index<Rank>) throws(Failure) {
        try _consume(index, element)
    }

    /// Drives this sink from a source using the given backend.
    ///
    /// The source and sink shapes must match. On success, the sink consumes one
    /// value for every index in the shape. If this throws, some indexes may
    /// already have been consumed and others may have been skipped, according to
    /// the backend failure semantics.
    @inlinable
    func _drain<B: Backend>(
        from pull: Pull<Rank, Failure, Element>,
        using _: B.Type,
        with context: borrowing B.Context
    ) async throws(ExecutionError<Failure, B.Failure>) {
        precondition(
            pull.shape == shape,
            "drain(from:using:with:) requires identical source and sink shapes " +
                "(source: \(pull.shape), sink: \(shape))"
        )
        try await B.parallelFor(shape, with: context) { ix throws(Failure) in
            let value = try pull.produce(at: ix)
            try self.consume(value, at: ix)
        }
    }

    /// Drives this sink from a source using the given backend.
    ///
    /// The source and sink shapes must match. On success, the sink consumes one
    /// value for every index in the shape. On failure, some indexes may already
    /// have been consumed and others may have been skipped, according to the
    /// backend failure semantics. A source or sink failure is returned as
    /// ``ExecutionError/body(_:)`` and an execution-machinery failure as
    /// ``ExecutionError/backend(_:)``. Constrained overloads remove an
    /// impossible side of this sum when either failure type is `Never`. Omit
    /// `context` to use ``Backend/defaultContext`` or pass an explicit context
    /// to select runtime backend state.
    @inlinable
    public func drain<B: Backend>(
        from pull: Pull<Rank, Failure, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(ExecutionError<Failure, B.Failure>) {
        try await _drain(from: pull, using: B.self, with: context)
    }

    /// Drives this sink using a backend that cannot fail independently.
    ///
    /// Specialisation of ``drain(from:using:with:)-21byw``.
    @inlinable
    public func drain<B: Backend>(
        from pull: Pull<Rank, Failure, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(Failure) where B.Failure == Never {
        try await _rethrowBody { () async throws(ExecutionError<Failure, Never>) in
            try await _drain(from: pull, using: B.self, with: context)
        }
    }

    /// Drives a nonthrowing source and sink using a potentially failing backend.
    ///
    /// Specialisation of ``drain(from:using:with:)-21byw``.
    @inlinable
    public func drain<B: Backend>(
        from pull: Pull<Rank, Failure, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where Failure == Never {
        try await _rethrowBackend { () async throws(ExecutionError<Never, B.Failure>) in
            try await _drain(from: pull, using: B.self, with: context)
        }
    }

    /// Drives a nonthrowing source and sink using a nonthrowing backend.
    ///
    /// Specialisation of ``drain(from:using:with:)-21byw``.
    @inlinable
    public func drain<B: Backend>(
        from pull: Pull<Rank, Failure, Element>,
        using _: B.Type,
        with context: B.Context = B.defaultContext
    ) async where Failure == Never, B.Failure == Never {
        await _rethrowNever { () async throws(ExecutionError<Never, Never>) in
            try await _drain(from: pull, using: B.self, with: context)
        }
    }
}

public extension Push where Failure == Never {
    /// Creates a non-throwing sink from an explicit shape and consumer.
    ///
    /// This overload lets the common non-throwing case infer `Failure == Never`.
    @inlinable
    init(shape: Shape<Rank>, consume: @Sendable @escaping (Index<Rank>, Element) -> Void) {
        self.shape = shape
        self._consume = consume
    }

    /// Creates a non-throwing sink that assigns into an initialized raw buffer.
    ///
    /// This overload lets the common non-throwing case infer `Failure == Never`.
    /// The buffer lifetime and exclusivity requirements are the same as the
    /// typed-failure `init(shape:into:)` overload.
    @inlinable
    init(shape: Shape<Rank>, into buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(shape, into: buffer)
    }

    /// Creates a non-throwing sink that initializes an uninitialized raw buffer.
    ///
    /// The buffer must have capacity for exactly `shape.size` uninitialized
    /// elements, stored in row-major order. The returned `Push` captures the
    /// buffer pointer: do not let the sink outlive the buffer, and do not access
    /// the buffer by any other path while this sink is being drained.
    ///
    /// On a successful drain, every element has been initialized exactly once.
    /// On failure, the partial-initialization contract is the same as the
    /// explicitly typed `init(shape:initializing:)` overload. This overload
    /// exists so context-free construction infers `Failure == Never`.
    @inlinable
    init(shape: Shape<Rank>, initializing buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(shape, initializing: buffer)
    }
}

/// The rank-1 buffer overloads are intentionally duplicated: the unconstrained
/// versions preserve an explicitly chosen failure type, while the `Failure == Never`
/// versions let simple non-throwing buffer sinks infer cleanly.
public extension Push where Rank == 1 {
    @inlinable
    internal init(_into buffer: UnsafeMutableBufferPointer<Element>) {
        let buffer = UncheckedSendable(buffer)
        self.shape = Shape([buffer.value.count])
        self._consume = { i, value in
            buffer.value[i[0]] = value
        }
    }

    @inlinable
    internal init(_initializing buffer: UnsafeMutableBufferPointer<Element>) {
        let buffer = UncheckedSendable(buffer)
        self.shape = Shape([buffer.value.count])
        self._consume = { i, value in
            buffer.value.initializeElement(at: i[0], to: value)
        }
    }

    /// Creates a one-dimensional sink that assigns into an initialized raw buffer.
    ///
    /// This overload preserves an explicitly chosen failure type.
    @inlinable
    init(into buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(_into: buffer)
    }

    /// Creates a one-dimensional sink that initializes an uninitialized raw buffer.
    ///
    /// This overload preserves an explicitly chosen failure type. The lifetime,
    /// exclusivity, and partial-initialization caveats are the same as the shaped
    /// `init(shape:initializing:)` overload.
    @inlinable
    init(initializing buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(_initializing: buffer)
    }
}

public extension Push where Rank == 1, Failure == Never {
    /// Creates a one-dimensional non-throwing sink that assigns into an initialized raw buffer.
    ///
    /// This overload lets the common non-throwing case infer `Failure == Never`.
    @inlinable
    init(into buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(_into: buffer)
    }

    /// Creates a one-dimensional non-throwing sink that initializes an uninitialized raw buffer.
    ///
    /// The lifetime, exclusivity, and partial-initialization caveats are the
    /// same as the shaped `init(shape:initializing:)` overload. This overload
    /// exists so context-free construction infers `Failure == Never`.
    @inlinable
    init(initializing buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(_initializing: buffer)
    }
}
