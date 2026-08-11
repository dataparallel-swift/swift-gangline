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

import Testing

package struct PropertyConfiguration: Sendable {
    package var testCount: Int
    package var maximumSize: Int
    package var maximumShrinkCount: Int
    package var seed: PropertySeed

    package init(
        testCount: Int = 100,
        maximumSize: Int = 100,
        maximumShrinkCount: Int = 1000,
        seed: PropertySeed = .random()
    ) {
        precondition(testCount > 0, "property test count must be positive")
        precondition(maximumSize >= 0, "property maximum size must be non-negative")
        precondition(maximumShrinkCount >= 0, "property maximum shrink count must be non-negative")
        self.testCount = testCount
        self.maximumSize = maximumSize
        self.maximumShrinkCount = maximumShrinkCount
        self.seed = seed
    }
}

package struct PropertyFailure<Value: Sendable>: Sendable {
    package let seed: PropertySeed
    package let caseSeed: PropertySeed
    package let iteration: Int
    package let size: Int
    package let originalValue: Value
    package let minimalValue: Value
    package let shrinkCount: Int
    package let failureDescription: String?

    fileprivate var comment: Comment {
        var lines = [
            "Property failed after \(iteration + 1) generated test(s).",
            "Replay seed: \(seed)",
            "Case seed: \(caseSeed); size: \(size)",
            "Original input: \(String(describingForTest: originalValue))",
            "Minimal input: \(String(describingForTest: minimalValue))",
            "Shrink candidates evaluated: \(shrinkCount)",
        ]
        if let failureDescription {
            lines.append("Failure: \(failureDescription)")
        }
        return Comment(rawValue: lines.joined(separator: "\n"))
    }
}

private enum PropertyEvaluation {
    case passed
    case failed(String?)
}

package func evaluateProperty<Value: Sendable>(
    _ generator: Generator<Value>,
    configuration: PropertyConfiguration = PropertyConfiguration(),
    _ property: (Value) async throws -> Bool
) async -> PropertyFailure<Value>? {
    var random = PropertyRandom(seed: configuration.seed)

    for iteration in 0 ..< configuration.testCount {
        let size = configuration.testCount == 1
            ? configuration.maximumSize
            : iteration * configuration.maximumSize / (configuration.testCount - 1)
        let caseSeed = PropertySeed(random.next())
        let original = generator.generate(size: size, seed: caseSeed)
        let originalEvaluation = await evaluate(original.value, property: property)
        guard case let .failed(originalDescription) = originalEvaluation else {
            continue
        }

        var minimal = original
        var minimalDescription = originalDescription
        var shrinkCount = 0
        while shrinkCount < configuration.maximumShrinkCount {
            var foundSmallerFailure = false
            for child in minimal.children() {
                guard shrinkCount < configuration.maximumShrinkCount else {
                    break
                }
                shrinkCount += 1
                let evaluation = await evaluate(child.value, property: property)
                if case let .failed(description) = evaluation {
                    minimal = child
                    minimalDescription = description
                    foundSmallerFailure = true
                    break
                }
            }
            if !foundSmallerFailure {
                break
            }
        }

        return PropertyFailure(
            seed: configuration.seed,
            caseSeed: caseSeed,
            iteration: iteration,
            size: size,
            originalValue: original.value,
            minimalValue: minimal.value,
            shrinkCount: shrinkCount,
            failureDescription: minimalDescription
        )
    }
    return nil
}

package func check<Value: Sendable>(
    _ generator: Generator<Value>,
    configuration: PropertyConfiguration = PropertyConfiguration(),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ property: (Value) async throws -> Bool
) async {
    if let failure = await evaluateProperty(generator, configuration: configuration, property) {
        recordPropertyFailure(failure, sourceLocation: sourceLocation)
    }
}

package func recordPropertyFailure(
    _ failure: PropertyFailure<some Sendable>,
    sourceLocation: SourceLocation
) {
    Issue.record(failure.comment, sourceLocation: sourceLocation)
}

private func evaluate<Value: Sendable>(
    _ value: Value,
    property: (Value) async throws -> Bool
) async -> PropertyEvaluation {
    do {
        return try await property(value) ? .passed : .failed(nil)
    } catch {
        return .failed(String(describingForTest: error))
    }
}
