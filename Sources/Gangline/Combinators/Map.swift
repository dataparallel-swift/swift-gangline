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
    /// Lazily transforms every element of this source.
    ///
    /// The returned source has the same shape and failure type. The transform
    /// runs only when the returned source is produced. It may throw the shared
    /// pipeline `Failure`.
    @inlinable
    func map<Result>(
        _ transform: @Sendable @escaping (Element) throws(Failure) -> Result
    ) -> Pull<Rank, Failure, Result> {
        Pull<Rank, Failure, Result>(shape: shape) { index throws(Failure) -> Result in
            let element = try produce(at: index)
            return try transform(element)
        }
    }
}

public extension Push {
    /// Lazily transforms incoming values before this sink consumes them.
    ///
    /// The returned sink has the same shape and failure type. The transform and
    /// this sink run only when the returned sink consumes a value. The transform
    /// may throw the shared pipeline `Failure`.
    @inlinable
    func contramap<Input>(
        _ transform: @Sendable @escaping (Input) throws(Failure) -> Element
    ) -> Push<Rank, Failure, Input> {
        Push<Rank, Failure, Input>(shape: shape) { index, input throws(Failure) in
            let element = try transform(input)
            try consume(element, at: index)
        }
    }

    /// Lazily transforms incoming values using an indexed auxiliary source.
    ///
    /// The source and sink must have identical shapes and failure types. At each
    /// index, `source` is produced before `transform` runs and this sink consumes
    /// the result.
    @inlinable
    func contramap<Auxiliary, Input>(
        with source: Pull<Rank, Failure, Auxiliary>,
        _ transform: @Sendable @escaping (Input, Auxiliary) throws(Failure) -> Element
    ) -> Push<Rank, Failure, Input> {
        precondition(shape == source.shape, "contramap(with:) requires identical shapes")
        return Push<Rank, Failure, Input>(shape: shape) { index, input throws(Failure) in
            let auxiliary = try source.produce(at: index)
            let element = try transform(input, auxiliary)
            try consume(element, at: index)
        }
    }

    /// Lazily transforms incoming values using two indexed auxiliary sources.
    ///
    /// The sources and sink must have identical shapes and failure types. At
    /// each index, `a` and `b` are produced from left to right before `transform`
    /// runs and this sink consumes the result.
    @inlinable
    func contramap<A, B, Input>(
        with a: Pull<Rank, Failure, A>,
        _ b: Pull<Rank, Failure, B>,
        _ transform: @Sendable @escaping (Input, A, B) throws(Failure) -> Element
    ) -> Push<Rank, Failure, Input> {
        precondition(
            shape == a.shape && a.shape == b.shape,
            "contramap(with:_:) requires identical shapes"
        )
        return Push<Rank, Failure, Input>(shape: shape) { index, input throws(Failure) in
            let aValue = try a.produce(at: index)
            let bValue = try b.produce(at: index)
            let element = try transform(input, aValue, bValue)
            try consume(element, at: index)
        }
    }
}
