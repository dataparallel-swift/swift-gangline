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
    /// Returns a lazy row-major view with `resultShape`.
    ///
    /// The result may have different extents and rank, but must contain the same
    /// number of elements. Each result index maps to the source index with the
    /// same row-major linear offset.
    @inlinable
    func reshape<let ResultRank: Int>(
        to resultShape: Shape<ResultRank>
    ) -> Pull<ResultRank, Failure, Element> {
        precondition(shape.size == resultShape.size, "reshape requires equal element counts")
        let sourceShape = shape
        return Pull<ResultRank, Failure, Element>(shape: resultShape) {
            (resultIndex: Index<ResultRank>) throws(Failure) -> Element in
            let linear = resultShape.linearize(resultIndex)
            return try produce(at: sourceShape.delinearize(linear))
        }
    }

    /// Returns a lazy one-dimensional row-major view of this source.
    @inlinable
    func flatten() -> Pull<1, Failure, Element> {
        reshape(to: Shape([shape.size]))
    }
}

public extension Push {
    /// Returns a lazy sink view with `sourceShape`.
    ///
    /// The source view may have different extents and rank, but must contain the
    /// same number of elements. Each source index maps to the destination index
    /// with the same row-major linear offset.
    @inlinable
    func reshape<let SourceRank: Int>(
        to sourceShape: Shape<SourceRank>
    ) -> Push<SourceRank, Failure, Element> {
        precondition(shape.size == sourceShape.size, "reshape requires equal element counts")
        let destinationShape = shape
        return Push<SourceRank, Failure, Element>(shape: sourceShape) {
            (sourceIndex: Index<SourceRank>, element: Element) throws(Failure) in
            let linear = sourceShape.linearize(sourceIndex)
            try consume(element, at: destinationShape.delinearize(linear))
        }
    }

    /// Returns a lazy one-dimensional row-major view of this sink.
    @inlinable
    func flatten() -> Push<1, Failure, Element> {
        reshape(to: Shape([shape.size]))
    }
}
