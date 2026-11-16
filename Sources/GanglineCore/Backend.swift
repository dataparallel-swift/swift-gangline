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

/// The general backend interface, callable asynchronously.
public typealias Backend = AsynchronousBackend

/// The interface to a specific data-parallel executor. Multiple backends can
/// coexist within a single program and are chosen per call site at compile
/// time. The conforming type provides a static implementation identity, while
/// ``Context`` carries the runtime-selected executor, device, stream, or other
/// configuration for one execution.
///
/// A production backend must make its ``parallelFor(_:with:_:)`` implementation
/// available for cross-module specialization, normally by declaring the
/// witness `@inlinable`. Gangline passes the fused pipeline to this method as
/// `body`; if the implementation is opaque at the terminal call site, the
/// compiler cannot inline that body into the backend's loop or kernel boundary,
/// and every element may retain closure-call and typed-error overhead.
///
/// This is a performance requirement rather than a semantic condition that the
/// protocol can enforce. Correctness-only reference backends may intentionally
/// omit cross-module specialization. Any public or internal declarations used
/// by an `@inlinable` witness must have visibility permitted by Swift's usual
/// `@inlinable` rules.
public protocol AsynchronousBackend: Sendable {
    /// Selects how body and backend failures are represented by this execution.
    associatedtype Errors: ExecutionErrorPolicy

    /// The failure type accepted by this backend configuration's indexed body.
    typealias BodyFailure = Errors.BodyFailure

    /// Failures originating in the backend rather than in the body.
    ///
    /// Examples include failures while allocating backend resources, launching
    /// work, or synchronizing at the completion barrier. A backend that cannot
    /// fail independently of the body uses `Never`. A backend that stops work
    /// because of task cancellation reports it through this type. `Never`
    /// excludes backend-origin cancellation failures; it does not mask task
    /// cancellation state or prevent the body from throwing its own error.
    typealias BackendFailure = Errors.BackendFailure

    /// The error thrown by execution, simplified by the selected error policy.
    typealias Failure = Errors.Failure

    /// Runtime state used for one execution.
    ///
    /// A context may identify a CPU pool and scheduling policy, a GPU device and
    /// stream, or another backend-specific execution environment. It must be
    /// safe to transfer across concurrency domains. The backend borrows it for
    /// the duration of ``parallelFor(_:with:_:)`` and must not retain it after
    /// that call returns or throws.
    ///
    /// Stateless backends use the default `Void` context.
    associatedtype Context: Sendable = Void

    /// The context used when a caller does not supply one explicitly.
    ///
    /// Obtaining this value must not fail. A backend that activates or acquires
    /// resources lazily performs that work in ``parallelFor(_:with:_:)`` and
    /// reports failures through ``BackendFailure``. The default may be shared,
    /// but must remain safe when independent terminal calls overlap.
    static var defaultContext: Context { get }

    /// Executes a closure in data-parallel over every index in `shape`.
    ///
    /// The name is the Swift spelling of the `parallel_for` term of art used by
    /// data-parallel systems such as oneTBB and SYCL, and parallels OpenMP's
    /// parallel loop construct. It communicates an unordered
    /// data-parallel loop and a backend scheduling or kernel boundary. It does
    /// not require a backend to use physical parallelism: a conforming reference
    /// backend may serialize the calls while preserving these semantics.
    ///
    /// Semantics:
    ///  - On success, `body(i)` ran exactly once for every index `i` in `shape`
    ///  - On failure, `body(i)` ran at most once for any index `i` in `shape`
    ///  - On failure, the backend may skip indexes that have not started yet
    ///  - Calls to `body` may run concurrently and in any order
    ///  - No call is made outside the range defined by `shape`
    ///  - Although `body` is `@escaping`, its escape is scoped to this call: a
    ///    backend may retain it while scheduling work, but must not retain it or
    ///    allow any work to invoke it after this function returns or throws
    ///  - Returning or throwing from this function is a full completion barrier
    ///    for every body execution that did start; those executions are complete
    ///    and their writes are visible
    ///  - If multiple calls to `body` throw, only one body error is reported,
    ///    chosen non-deterministically.
    ///
    /// Cancellation is an optional backend policy because Swift task
    /// cancellation is cooperative. A cancellation-aware backend reports
    /// cancellation through `Errors.backend` and may skip body
    /// invocations that have not begun. It must not interrupt a body invocation
    /// that has begun, and the full completion barrier still applies before the
    /// function returns or throws. A cancellation request may race with normal
    /// completion; success is valid if all work completes before the request is
    /// observed. If cancellation races with another failure, the backend may
    /// report either while preserving its origin classification.
    ///
    /// A backend must document its cancellation policy and latency. In
    /// particular, a GPU backend may prevent submission, stop submitting later
    /// chunks, or use a cooperative device flag before beginning an indexed
    /// body. It need not promise that an already submitted command can be
    /// preempted. Even after observing cancellation, it must wait until every
    /// submitted command reaches a terminal state before returning; abandoning
    /// work that can still access the body or captured storage violates this
    /// protocol.
    ///
    /// A backend that does not react to cancellation must still complete the
    /// whole domain on success. This does not imply cancellation shielding:
    /// body code may observe its current task's cancellation state and react
    /// independently. Task scope and cancellation visibility are backend-specific.
    ///
    /// Cancellation thrown explicitly by `body` remains a `.body` failure. Code
    /// lowered to a device must not assume that Swift task-cancellation APIs are
    /// available inside the device body; device-side cooperation is a backend
    /// lowering concern.
    ///
    /// ``Errors`` preserves the failure origin. Its `classify` operation returns
    /// an ``ExecutionError`` with the following meaning:
    ///
    ///  - `.body(error)` means that `error` is exactly an error thrown by one
    ///    invocation of `body`.
    ///  - `.backend(error)` means that `error` originated outside `body` in the
    ///    backend's execution machinery.
    ///
    /// A backend must not report a body error as `.backend` or a backend error
    /// as `.body`. If body and backend failures both occur during one execution,
    /// the backend may report either one, but the selected error must retain its
    /// correct classification. `BackendFailure == Never` rules out `.backend`, and
    /// `BodyFailure == Never` rules out `.body`.
    ///
    /// ``BodyErrors`` reports body errors directly, ``BackendErrors`` reports
    /// backend errors directly, and ``CombinedErrors`` reports the tagged sum.
    /// A policy whose execution failure is `Never` makes the call nonthrowing.
    /// Contextual value selectors choose the policy before execution. The token
    /// selects a static implementation; runtime state belongs in ``Context``.
    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(Failure)
}

public extension AsynchronousBackend where Context == Void {
    /// The empty context used by a stateless backend.
    @inlinable
    static var defaultContext: Void {
        ()
    }
}

public extension AsynchronousBackend {
    /// Executes over every index using ``defaultContext``.
    ///
    /// This convenience preserves the context-free spelling for backends with a
    /// useful default. Terminals pass their selected context directly to the
    /// context-taking protocol requirement.
    @inlinable
    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(Failure) {
        try await parallelFor(shape, with: defaultContext, body)
    }
}

/// A backend that also completes execution synchronously on the calling thread.
///
/// Synchronous does not mean sequential: implementations may use other workers,
/// but must join all started work before returning or throwing. The default
/// asynchronous interface calls this implementation; it does not offload work
/// or make a blocking implementation cooperative.
public protocol SynchronousBackend: AsynchronousBackend {
    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) throws(Failure)
}

public extension SynchronousBackend {
    @inlinable
    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) async throws(Failure) {
        // A named synchronous scope selects the sync witness without capturing
        // or copying the borrowed context in a forwarding closure.
        try _parallelForSynchronously(shape, with: context, body)
    }

    @inlinable
    internal static func _parallelForSynchronously<let Rank: Int>(
        _ shape: Shape<Rank>,
        with context: borrowing Context,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) throws(Failure) {
        try parallelFor(shape, with: context, body)
    }

    /// Executes synchronously using the default context.
    @inlinable
    static func parallelFor<let Rank: Int>(
        _ shape: Shape<Rank>,
        _ body: @Sendable @escaping (Index<Rank>) throws(BodyFailure) -> Void
    ) throws(Failure) {
        try parallelFor(shape, with: defaultContext, body)
    }
}
