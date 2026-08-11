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

package func shapeGenerator<let Rank: Int>(
    extents: ClosedRange<Int> = 0 ... 8,
    maximumSize: Int = 64
) -> Generator<Shape<Rank>> {
    precondition(Rank >= 0, "generated shape rank must be non-negative")
    precondition(extents.lowerBound >= 0, "generated shape extents must be non-negative")
    precondition(maximumSize >= 0, "generated shape maximum size must be non-negative")
    if Rank == 0 {
        precondition(maximumSize >= 1, "a scalar shape requires a maximum size of at least one")
    }

    var computedMinimumSuffixSize = [Int](repeating: 1, count: Rank + 1)
    if extents.lowerBound > 0 {
        for dimension in (0 ..< Rank).reversed() {
            let product = computedMinimumSuffixSize[dimension + 1]
                .multipliedReportingOverflow(by: extents.lowerBound)
            precondition(
                !product.overflow && product.partialValue <= maximumSize,
                "no shape in the requested extent range fits within the maximum size"
            )
            computedMinimumSuffixSize[dimension] = product.partialValue
        }
    }
    let minimumSuffixSize = computedMinimumSuffixSize

    return Generator<Shape<Rank>> { size, seed in
        var random = PropertyRandom(seed: seed)
        var extentTrees = [ShrinkTree<Int>]()
        var partialSize = 1
        var isEmpty = false

        for dimension in 0 ..< Rank {
            let reservedSize = extents.lowerBound > 0
                ? minimumSuffixSize[dimension + 1]
                : 1
            let upperBound = isEmpty
                ? extents.upperBound
                : min(extents.upperBound, maximumSize / partialSize / reservedSize)
            let component = Generator<Int>.integers(
                in: extents.lowerBound ... upperBound
            ).generate(size: size, seed: PropertySeed(random.next()))
            extentTrees.append(component)
            if component.value == 0 {
                isEmpty = true
            } else if !isEmpty {
                partialSize *= component.value
            }
        }

        return makeShapeTree(extentTrees)
    }
}

private func makeShapeTree<let Rank: Int>(
    _ extentTrees: [ShrinkTree<Int>]
) -> ShrinkTree<Shape<Rank>> {
    let extent = Index<Rank> { dimension in
        extentTrees[dimension].value
    }
    return ShrinkTree(Shape(extent)) {
        var children = [ShrinkTree<Shape<Rank>>]()
        for dimension in 0 ..< Rank {
            for component in extentTrees[dimension].children() {
                var childExtents = extentTrees
                childExtents[dimension] = component
                children.append(makeShapeTree(childExtents))
            }
        }
        return children
    }
}
