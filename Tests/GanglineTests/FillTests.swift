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

import Gangline
import GanglineSequential
import Testing

private enum RepeatingFailure: Error, Sendable {
    case unused
}

@Suite("Fill")
struct FillTests {
    @Test func repeatingInitializerInfersNeverAndFillsEveryIndex() async {
        func acceptsNever(_ source: Pull<2, Never, Int>) -> Pull<2, Never, Int> {
            source
        }

        let source = Pull(shape: Shape<2>([2, 3]), repeating: 7)

        #expect(await Array(acceptsNever(source), using: Seq.self) == [7, 7, 7, 7, 7, 7])
    }

    @Test func repeatingInitializerSupportsScalarAndEmptyShapes() async {
        let scalar = Pull(shape: Shape<0>([]), repeating: "value")
        let empty = Pull(shape: Shape<2>([2, 0]), repeating: "value")

        #expect(await Array(scalar, using: Seq.self) == ["value"])
        #expect(await Array(empty, using: Seq.self).isEmpty)
    }

    @Test func repeatingInitializerPreservesExplicitFailureType() throws {
        let source: Pull<1, RepeatingFailure, Int> = Pull(shape: Shape([2]), repeating: 42)

        #expect(try source.produce(at: [0]) == 42)
        #expect(try source.produce(at: [1]) == 42)
    }

    @Test func freeFillBuildsNonthrowingSource() async {
        func acceptsNever(_ source: Pull<2, Never, String>) -> Pull<2, Never, String> {
            source
        }

        let source = fill(shape: Shape<2>([2, 2]), repeating: "value")

        #expect(await Array(acceptsNever(source), using: Seq.self) == ["value", "value", "value", "value"])
    }
}
