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

@frozen
public struct WrappedIndex<let Rank: Int>: Sendable, Equatable, Hashable,
    CustomStringConvertible, ExpressibleByArrayLiteral
{
    @usableFromInline
    var components: InlineArray<Rank, Int>

    @inlinable
    public init(_ components: InlineArray<Rank, Int>) {
        self.components = components
    }

    @inlinable
    public init(arrayLiteral elements: Int...) {
        precondition(elements.count == Rank)
        components = InlineArray { elements[$0] }
    }

    @inlinable
    public subscript(axis: Int) -> Int {
        get { components[axis] }
        set { components[axis] = newValue }
    }

    @inlinable
    public static func == (lhs: Self, rhs: Self) -> Bool {
        for axis in 0 ..< Rank {
            if lhs[axis] != rhs[axis] {
                return false
            }
        }
        return true
    }

    @inlinable
    public func hash(into hasher: inout Hasher) {
        for axis in 0 ..< Rank {
            hasher.combine(self[axis])
        }
    }

    public var description: String {
        "[" + (0 ..< Rank).map { String(self[$0]) }.joined(separator: ", ") + "]"
    }
}

public extension WrappedIndex where Rank == 2 {
    @inlinable
    init(_ first: Int, _ second: Int) {
        self.init([first, second])
    }
}

@inline(never)
public func opaqueWrappedSum(_ index: WrappedIndex<2>) -> Int {
    index[0] &+ index[1]
}

@inline(never)
public func opaqueInlineSum(_ index: InlineArray<2, Int>) -> Int {
    index[0] &+ index[1]
}
