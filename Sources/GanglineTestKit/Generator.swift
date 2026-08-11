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

package struct PropertySeed: Equatable, Sendable {
    package let rawValue: UInt64

    package init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    package static func random() -> Self {
        var random = SystemRandomNumberGenerator()
        return Self(random.next())
    }
}

extension PropertySeed: CustomStringConvertible {
    package var description: String {
        let digits = String(rawValue, radix: 16)
        return "0x" + String(repeating: "0", count: 16 - digits.count) + digits
    }
}

package struct PropertyRandom {
    private var state: UInt64

    package init(seed: PropertySeed) {
        self.state = seed.rawValue
    }

    package mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    package mutating func next(upperBound: UInt64) -> UInt64 {
        precondition(upperBound > 0, "random upper bound must be positive")
        let threshold = (0 &- upperBound) % upperBound
        while true {
            let value = next()
            if value >= threshold {
                return value % upperBound
            }
        }
    }
}

package struct ShrinkTree<Value: Sendable>: Sendable {
    package let value: Value
    private let produceChildren: @Sendable () -> [Self]

    package init(
        _ value: Value,
        children: @Sendable @escaping () -> [Self] = { [] }
    ) {
        self.value = value
        self.produceChildren = children
    }

    package func children() -> [Self] {
        produceChildren()
    }

    package func map<Mapped: Sendable>(
        _ transform: @Sendable @escaping (Value) -> Mapped
    ) -> ShrinkTree<Mapped> {
        ShrinkTree<Mapped>(transform(value)) {
            children().map { $0.map(transform) }
        }
    }
}

package struct Generator<Value: Sendable>: Sendable {
    private let produce: @Sendable (Int, PropertySeed) -> ShrinkTree<Value>

    package init(
        _ produce: @Sendable @escaping (Int, PropertySeed) -> ShrinkTree<Value>
    ) {
        self.produce = produce
    }

    package func generate(size: Int, seed: PropertySeed) -> ShrinkTree<Value> {
        produce(size, seed)
    }

    package func map<Mapped: Sendable>(
        _ transform: @Sendable @escaping (Value) -> Mapped
    ) -> Generator<Mapped> {
        Generator<Mapped> { size, seed in
            generate(size: size, seed: seed).map(transform)
        }
    }

    package func flatMap<Mapped: Sendable>(
        _ transform: @Sendable @escaping (Value) -> Generator<Mapped>
    ) -> Generator<Mapped> {
        Generator<Mapped> { size, seed in
            var random = PropertyRandom(seed: seed)
            let outerSeed = PropertySeed(random.next())
            let innerSeed = PropertySeed(random.next())
            let outer = generate(size: size, seed: outerSeed)
            return bind(outer, size: size, seed: innerSeed, transform: transform)
        }
    }

    package static func constant(_ value: Value) -> Self {
        Self { _, _ in ShrinkTree(value) }
    }
}

private func bind<Outer: Sendable, Inner: Sendable>(
    _ outer: ShrinkTree<Outer>,
    size: Int,
    seed: PropertySeed,
    transform: @Sendable @escaping (Outer) -> Generator<Inner>
) -> ShrinkTree<Inner> {
    let inner = transform(outer.value).generate(size: size, seed: seed)
    return ShrinkTree(inner.value) {
        inner.children() + outer.children().map {
            bind($0, size: size, seed: seed, transform: transform)
        }
    }
}

package extension Generator where Value == Int {
    static func integers(
        in range: ClosedRange<Int>,
        shrinkingToward origin: Int? = nil
    ) -> Self {
        let origin = origin ?? range.lowerBound
        precondition(range.contains(origin), "integer shrink origin must be within the generated range")

        let span = range.upperBound.subtractingReportingOverflow(range.lowerBound)
        precondition(!span.overflow, "integer generator range is too wide")

        return Self { size, seed in
            let radius = max(size, 0)
            let lowerCandidate = origin.subtractingReportingOverflow(radius)
            let upperCandidate = origin.addingReportingOverflow(radius)
            let sizedLowerBound = max(
                range.lowerBound,
                lowerCandidate.overflow ? Int.min : lowerCandidate.partialValue
            )
            let sizedUpperBound = min(
                range.upperBound,
                upperCandidate.overflow ? Int.max : upperCandidate.partialValue
            )
            let sizedSpan = sizedUpperBound - sizedLowerBound
            var random = PropertyRandom(seed: seed)
            let offset = Int(random.next(upperBound: UInt64(sizedSpan) + 1))
            return integerTree(sizedLowerBound + offset, origin: origin)
        }
    }
}

private func integerTree(_ value: Int, origin: Int) -> ShrinkTree<Int> {
    ShrinkTree(value) {
        guard value != origin else {
            return []
        }

        var candidates = [origin]
        var distance = (value - origin) / 2
        while distance != 0 {
            candidates.append(origin + distance)
            distance /= 2
        }
        return candidates.map { integerTree($0, origin: origin) }
    }
}
