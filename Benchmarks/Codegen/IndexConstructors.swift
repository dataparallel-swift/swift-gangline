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

func requireRank<let Rank: Int>(_: Index<Rank>, _: Shape<Rank>) {}

func inferredConstructors() {
    let scalar = Index()
    requireRank(scalar, Shape(Index()))
    requireRank(Index([]), Shape([]))
    requireRank(Index(2), Shape([2]))
    requireRank(Index(2, 3), Shape([2, 3]))
    requireRank(Index(2, 3, 4), Shape([2, 3, 4]))
    requireRank(Index([2, 3, 4, 5]), Shape([2, 3, 4, 5]))
    requireRank(Index(2, 3), Shape(Index(2, 3)))
    requireRank(Index([]), Shape(Index([])))
    let scalarShape = Shape()
    let vectorShape = Shape(2)
    let matrixShape = Shape(2, 3)
    let volumeShape = Shape(2, 3, 4)
    requireRank(Index(), scalarShape)
    requireRank(Index(0), vectorShape)
    requireRank(Index(0, 0), matrixShape)
    requireRank(Index(0, 0, 0), volumeShape)
}

#if BARE_LITERAL
    let invalid: Index<2> = [1, 2]
#elseif WRONG_RANK_ZERO
    let invalid = Index<1>()
#elseif WRONG_INLINE_COUNT
    let invalid = Index<2>([1, 2, 3])
#elseif WRONG_RANK_ONE
    let invalid = Index<2>(1)
#elseif WRONG_RANK_TWO
    let invalid = Index<3>(1, 2)
#elseif WRONG_RANK_THREE
    let invalid = Index<2>(1, 2, 3)
#elseif WRONG_SHAPE_COUNT
    let invalid = Shape<2>([2, 3, 4])
#elseif WRONG_SHAPE_RANK
    let invalid: Shape<2> = Shape(Index(2, 3, 4))
#endif
