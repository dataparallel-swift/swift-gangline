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

public extension Pull {
    /// Changes the typed failure channel for this source.
    ///
    /// Use this to combine sources that report different typed errors by mapping
    /// them into a shared pipeline error.
    ///
    /// ```swift
    /// enum ReadError: Error { case missing }
    /// enum PipelineError: Error { case read(ReadError) }
    ///
    /// let source: Pull<1, ReadError, Int> = ...
    /// let unified = source.mapError { PipelineError.read($0) }
    /// // unified is Pull<1, PipelineError, Int>
    /// ```
    @inlinable
    func mapError<NewFailure: Error>(
        _ transform: @Sendable @escaping (Failure) -> NewFailure
    ) -> Pull<Rank, NewFailure, Element> {
        Pull<Rank, NewFailure, Element>(shape: shape) { index throws(NewFailure) in
            do throws(Failure) {
                return try produce(at: index)
            } catch {
                throw transform(error)
            }
        }
    }
}

public extension Pull where Failure == Never {
    /// Changes a non-throwing source to use `NewFailure` as its failure type.
    ///
    /// This operation does not execute the source or introduce a failure. Use it
    /// before composing a non-throwing source with a fallible pipeline.
    @inlinable
    func setFailureType<NewFailure: Error>(
        to _: NewFailure.Type
    ) -> Pull<Rank, NewFailure, Element> {
        Pull<Rank, NewFailure, Element>(shape: shape) { index in
            produce(at: index)
        }
    }
}

public extension Push {
    /// Changes the typed failure channel for this sink.
    ///
    /// Use this to combine sinks that report different typed errors by mapping
    /// them into a shared pipeline error.
    ///
    /// ```swift
    /// enum WriteError: Error { case refused }
    /// enum PipelineError: Error { case write(WriteError) }
    ///
    /// let sink: Push<1, WriteError, Int> = ...
    /// let unified = sink.mapError { PipelineError.write($0) }
    /// // unified is Push<1, PipelineError, Int>
    /// ```
    @inlinable
    func mapError<NewFailure: Error>(
        _ transform: @Sendable @escaping (Failure) -> NewFailure
    ) -> Push<Rank, NewFailure, Element> {
        Push<Rank, NewFailure, Element>(shape: shape) { index, element throws(NewFailure) in
            do throws(Failure) {
                try consume(element, at: index)
            } catch {
                throw transform(error)
            }
        }
    }
}

public extension Push where Failure == Never {
    /// Changes a non-throwing sink to use `NewFailure` as its failure type.
    ///
    /// This operation does not execute the sink or introduce a failure. Use it
    /// before composing a non-throwing sink with a fallible pipeline.
    @inlinable
    func setFailureType<NewFailure: Error>(
        to _: NewFailure.Type
    ) -> Push<Rank, NewFailure, Element> {
        Push<Rank, NewFailure, Element>(shape: shape) { index, element in
            consume(element, at: index)
        }
    }
}
