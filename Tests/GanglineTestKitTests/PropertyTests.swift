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
import GanglineTestKit
import Testing

@Suite("Property test harness")
struct PropertyTests {
    @Test func generatedShapesRoundTripLinearization() async {
        let generator: Generator<Shape<3>> = shapeGenerator(
            extents: 0 ... 8,
            maximumSize: 64
        )
        let configuration = PropertyConfiguration(
            testCount: 100,
            maximumSize: 64,
            seed: PropertySeed(0x5EED)
        )

        await check(generator, configuration: configuration) { shape in
            for linear in 0 ..< shape.size {
                if shape.linearize(shape.delinearize(linear)) != linear {
                    return false
                }
            }
            return true
        }
    }

    @Test func mappedGeneratorShrinksAndReplaysFailures() async throws {
        let generator = Generator<Int>.integers(in: 0 ... 100).map { $0 * 2 }
        let configuration = PropertyConfiguration(
            testCount: 1,
            maximumSize: 100,
            seed: PropertySeed(0x1234_5678)
        )

        let first = try #require(await evaluateProperty(generator, configuration: configuration) {
            $0 < 8
        })
        let replay = try #require(await evaluateProperty(generator, configuration: configuration) {
            $0 < 8
        })

        #expect(first.originalValue == replay.originalValue)
        #expect(first.minimalValue == 8)
        #expect(first.minimalValue == replay.minimalValue)
        #expect(first.caseSeed == replay.caseSeed)
        #expect(first.shrinkCount > 0)
    }

    @Test func shapeGeneratorReservesSpaceForNonzeroMinimumExtents() {
        let generator: Generator<Shape<3>> = shapeGenerator(
            extents: 2 ... 8,
            maximumSize: 8
        )

        for seed in 0 ..< 100 {
            let shape = generator.generate(
                size: 100,
                seed: PropertySeed(UInt64(seed))
            ).value
            #expect(shape == Shape<3>([2, 2, 2]))
        }
    }
}
