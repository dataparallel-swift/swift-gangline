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

import IndexWrapperFixture

func checkLayout<let Rank: Int>(_: WrappedIndex<Rank>.Type) {
    precondition(MemoryLayout<WrappedIndex<Rank>>.size == MemoryLayout<InlineArray<Rank, Int>>.size)
    precondition(MemoryLayout<WrappedIndex<Rank>>.stride == MemoryLayout<InlineArray<Rank, Int>>.stride)
    precondition(MemoryLayout<WrappedIndex<Rank>>.alignment == MemoryLayout<InlineArray<Rank, Int>>.alignment)
}

@main
enum Checks {
    static func main() {
        checkLayout(WrappedIndex<0>.self)
        checkLayout(WrappedIndex<1>.self)
        checkLayout(WrappedIndex<2>.self)
        checkLayout(WrappedIndex<3>.self)
        checkLayout(WrappedIndex<8>.self)
        let empty = WrappedIndex([])
        let emptyLiteral: WrappedIndex<0> = []
        precondition(empty == emptyLiteral)
        let inferred = WrappedIndex([3, 4])
        let contextual: WrappedIndex<2> = [3, 4]
        precondition(inferred == contextual)
        precondition(WrappedIndex(3, 4) == inferred)
        precondition(Set([inferred, contextual]).count == 1)
        precondition(inferred.description == "[3, 4]")
        var modified = inferred
        modified[1] = 8
        precondition(modified[1] == 8 && inferred[1] == 4)
        for makeSum in [inline, arguments, literal, opaqueInline, opaqueArguments,
                        opaqueLiteral, aliasOpaque, generic]
        {
            precondition(makeSum(3, 4) == 7)
            precondition(makeSum(Int.max, 1) == Int.min)
        }
        let input = Array(0 ..< 1024)
        input.withUnsafeBufferPointer { buffer in
            precondition(wrapperLoop(buffer.baseAddress!, buffer.count) == 1_047_552)
            precondition(aliasLoop(buffer.baseAddress!, buffer.count) == 1_047_552)
        }
        print("layout (ranks 0, 1, 2, 3, 8), inference, mutation, equality, hash and description passed")
    }
}
