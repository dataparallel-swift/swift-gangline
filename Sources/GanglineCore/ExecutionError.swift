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

/// Distinguishes a failure from a data-parallel body from a failure or execution
/// outcome originating in the backend.
///
/// This enum is deliberately frozen because its cases are the complete origin
/// taxonomy: an error either comes from an indexed body invocation or from the
/// execution machinery outside it. Backend-specific outcomes, including
/// cancellation observed by a backend, belong in `BackendFailure` rather than
/// in additional cases. Freezing the taxonomy permits exhaustive origin
/// classification, including elimination of an impossible `Never` case.
@frozen
public enum ExecutionError<BodyFailure: Error, BackendFailure: Error>: Error {
    /// The body threw this error while processing an index.
    case body(BodyFailure)

    /// The backend reported an error or execution outcome outside the body, for
    /// example while launching, synchronizing, or observing cancellation.
    case backend(BackendFailure)
}

extension ExecutionError: Hashable where BodyFailure: Hashable, BackendFailure: Hashable {}
extension ExecutionError: Equatable where BodyFailure: Equatable, BackendFailure: Equatable {}

/// A static representation of the two possible execution failure origins.
///
/// Injection and classification must preserve the original error and its origin.
/// A backend chooses a policy when its selection token is constructed, not for
/// each element. Generic callers propagate ``Failure`` without computing a union.
public protocol ExecutionErrorPolicy {
    /// The error thrown by an indexed body invocation, or `Never` for a nonthrowing body.
    associatedtype BodyFailure: Error

    /// The error reported by the backend outside the body, or `Never` if it cannot fail independently.
    associatedtype BackendFailure: Error

    /// The error type thrown by execution under this policy.
    associatedtype Failure: Error

    /// Represents a body error as an execution failure.
    static func body(_ error: BodyFailure) -> Failure

    /// Represents a backend error as an execution failure.
    static func backend(_ error: BackendFailure) -> Failure

    /// Recovers the original error and its origin from an execution failure.
    static func classify(_ error: Failure) -> ExecutionError<BodyFailure, BackendFailure>
}

/// Reports body failures directly when execution cannot fail independently.
public enum BodyErrors<E: Error>: ExecutionErrorPolicy {
    public typealias BodyFailure = E
    public typealias BackendFailure = Never
    public typealias Failure = E
    @inlinable public static func body(_ error: E) -> E {
        error
    }

    @inlinable public static func backend(_: Never) -> E {}
    @inlinable public static func classify(_ error: E) -> ExecutionError<E, Never> {
        .body(error)
    }
}

/// Reports backend failures directly when the indexed body cannot fail.
public enum BackendErrors<E: Error>: ExecutionErrorPolicy {
    public typealias BodyFailure = Never
    public typealias BackendFailure = E
    public typealias Failure = E
    @inlinable public static func body(_: Never) -> E {}
    @inlinable public static func backend(_ error: E) -> E {
        error
    }

    @inlinable public static func classify(_ error: E) -> ExecutionError<Never, E> {
        .backend(error)
    }
}

/// Preserves both failure origins when either can occur.
public enum CombinedErrors<Body: Error, Executor: Error>: ExecutionErrorPolicy {
    public typealias BodyFailure = Body
    public typealias BackendFailure = Executor
    public typealias Failure = ExecutionError<Body, Executor>
    @inlinable public static func body(_ error: Body) -> Failure {
        .body(error)
    }

    @inlinable public static func backend(_ error: Executor) -> Failure {
        .backend(error)
    }

    @inlinable public static func classify(_ error: Failure) -> Failure {
        error
    }
}
