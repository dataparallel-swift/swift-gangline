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
/// let shape = Shape(4)
/// let nonnegative = Push<1, ValidationError, Int>(shape: shape) {
///     (ix: Index<1>, value: Int) throws(ValidationError) -> Void in
///     if value < 0 { throw .negative }
/// }
/// ```
///
/// Non-throwing sinks infer `Failure == Never`:
///
/// ```swift
/// let ignore = Push(shape: Shape(3)) { (_: Index<1>, _: Int) in }
/// // ignore is Push<1, Never, Int>
/// ```
///
/// `Sendable` describes the sink's captured consumer, not its `Element` type
/// or exclusive ownership of stored values. Borrowed storage still requires
/// caller-managed lifetime; mutable state reachable through elements requires
/// compatible access across all evaluations.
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

    /// Creates a sink that assigns into an initialised raw buffer.
    ///
    /// The buffer must contain exactly `shape.size` initialised elements, stored
    /// in row-major order. The returned `Push` captures the buffer pointer: do
    /// not let the sink outlive the buffer, and do not access the buffer by any
    /// other path while this sink is being drained. Assignment is not
    /// initialisation, even when `Element` is a primitive type; use
    /// `init(shape:initializing:)` for uninitialised storage.
    /// Distinct slots can reference the same mutable object; the caller must
    /// also prevent conflicting accesses through aliases to such objects.
    ///
    /// If draining through this sink throws, some elements may already have been
    /// assigned and others may be unchanged. Because the buffer was already
    /// initialised, normal buffer cleanup remains valid after failure.
    @inlinable
    public init(shape: Shape<Rank>, into buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(shape, into: buffer)
    }

    /// Creates a sink that initialises an uninitialised raw buffer.
    ///
    /// The buffer must have capacity for exactly `shape.size` uninitialised
    /// elements, stored in row-major order. The returned `Push` captures the
    /// buffer pointer: do not let the sink outlive the buffer, and do not access
    /// the buffer by any other path while this sink is being drained.
    ///
    /// On a successful drain, every element has been initialised exactly once.
    /// If the source, sink, or backend throws, an unspecified subset may have
    /// been initialised. The whole buffer must not be read as initialised after
    /// failure. Nontrivial elements require external initialisation tracking for
    /// correct destruction; `BitwiseCopyable` storage can be discarded without
    /// element destruction.
    /// Initialising distinct slots does not establish exclusive ownership of
    /// any mutable objects referenced by their elements.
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
    /// value for every index in the shape. On failure, some indexes may already
    /// have been consumed and others may have been skipped, according to the
    /// backend failure semantics. Source and sink errors are body failures.
    /// The backend's error policy reports direct errors or an ``ExecutionError``
    /// preserving their origin. Omit `context` to use
    /// ``AsynchronousBackend/defaultContext`` or pass an explicit context
    /// to select runtime backend state.
    @inlinable
    public func drain<B: Backend>(
        from pull: Pull<Rank, Failure, Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) async throws(B.Failure) where B.BodyFailure == Failure {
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

    /// Synchronous execution using the selected backend.
    ///
    /// Shares the storage and failure contract of ``drain(from:using:with:)-9p7a3``.
    @inlinable
    public func drain<B: SynchronousBackend>(
        from pull: Pull<Rank, Failure, Element>,
        using _: B,
        with context: B.Context = B.defaultContext
    ) throws(B.Failure) where B.BodyFailure == Failure {
        precondition(
            pull.shape == shape,
            "drain(from:using:with:) requires identical source and sink shapes " +
                "(source: \(pull.shape), sink: \(shape))"
        )
        try B.parallelFor(shape, with: context) { ix throws(Failure) in
            let value = try pull.produce(at: ix)
            try self.consume(value, at: ix)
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

    /// Creates a non-throwing sink that assigns into an initialised raw buffer.
    ///
    /// This overload lets the common non-throwing case infer `Failure == Never`.
    /// The buffer lifetime and exclusivity requirements are the same as the
    /// typed-failure `init(shape:into:)` overload.
    @inlinable
    init(shape: Shape<Rank>, into buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(shape, into: buffer)
    }

    /// Creates a non-throwing sink that initialises an uninitialised raw buffer.
    ///
    /// The buffer must have capacity for exactly `shape.size` uninitialised
    /// elements, stored in row-major order. The returned `Push` captures the
    /// buffer pointer: do not let the sink outlive the buffer, and do not access
    /// the buffer by any other path while this sink is being drained.
    ///
    /// On a successful drain, every element has been initialised exactly once.
    /// On failure, the partial-initialisation contract is the same as the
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
        self.shape = Shape(buffer.value.count)
        self._consume = { i, value in
            buffer.value[i[0]] = value
        }
    }

    @inlinable
    internal init(_initializing buffer: UnsafeMutableBufferPointer<Element>) {
        let buffer = UncheckedSendable(buffer)
        self.shape = Shape(buffer.value.count)
        self._consume = { i, value in
            buffer.value.initializeElement(at: i[0], to: value)
        }
    }

    /// Creates a one-dimensional sink that assigns into an initialised raw buffer.
    ///
    /// This overload preserves an explicitly chosen failure type.
    @inlinable
    init(into buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(_into: buffer)
    }

    /// Creates a one-dimensional sink that initialises an uninitialised raw buffer.
    ///
    /// This overload preserves an explicitly chosen failure type. The lifetime,
    /// exclusivity, and partial-initialisation caveats are the same as the shaped
    /// `init(shape:initializing:)` overload.
    @inlinable
    init(initializing buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(_initializing: buffer)
    }
}

public extension Push where Rank == 1, Failure == Never {
    /// Creates a one-dimensional non-throwing sink that assigns into an initialised raw buffer.
    ///
    /// This overload lets the common non-throwing case infer `Failure == Never`.
    /// The storage and concurrent-access requirements are the same as
    /// `init(shape:into:)`.
    @inlinable
    init(into buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(_into: buffer)
    }

    /// Creates a one-dimensional non-throwing sink that initialises an uninitialised raw buffer.
    ///
    /// The lifetime, exclusivity, and partial-initialisation caveats are the
    /// same as the shaped `init(shape:initializing:)` overload. This overload
    /// exists so context-free construction infers `Failure == Never`.
    @inlinable
    init(initializing buffer: UnsafeMutableBufferPointer<Element>) {
        self.init(_initializing: buffer)
    }
}
