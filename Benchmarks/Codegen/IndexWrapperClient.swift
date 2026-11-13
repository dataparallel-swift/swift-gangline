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

@_silgen_name("index_wrapper_inline")
public func inline(_ a: Int, _ b: Int) -> Int {
    let index = WrappedIndex([a, b])
    return index[0] &+ index[1]
}

@_silgen_name("index_wrapper_arguments")
public func arguments(_ a: Int, _ b: Int) -> Int {
    let index = WrappedIndex(a, b)
    return index[0] &+ index[1]
}

@_silgen_name("index_wrapper_literal")
public func literal(_ a: Int, _ b: Int) -> Int {
    let index: WrappedIndex<2> = [a, b]
    return index[0] &+ index[1]
}

@_silgen_name("index_wrapper_opaque_inline")
public func opaqueInline(_ a: Int, _ b: Int) -> Int {
    opaqueWrappedSum(WrappedIndex([a, b]))
}

@_silgen_name("index_wrapper_opaque_arguments")
public func opaqueArguments(_ a: Int, _ b: Int) -> Int {
    opaqueWrappedSum(WrappedIndex(a, b))
}

@_silgen_name("index_wrapper_opaque_literal")
public func opaqueLiteral(_ a: Int, _ b: Int) -> Int {
    opaqueWrappedSum([a, b])
}

@_silgen_name("index_alias_opaque")
public func aliasOpaque(_ a: Int, _ b: Int) -> Int {
    opaqueInlineSum([a, b])
}

@inlinable
public func genericMake<let Rank: Int>(_ values: InlineArray<Rank, Int>) -> WrappedIndex<Rank> {
    WrappedIndex(values)
}

@_silgen_name("index_wrapper_generic")
public func generic(_ a: Int, _ b: Int) -> Int {
    let index = genericMake([a, b])
    return index[0] &+ index[1]
}

@_silgen_name("index_wrapper_loop")
public func wrapperLoop(_ input: UnsafePointer<Int>, _ count: Int) -> Int {
    var result = 0
    for offset in 0 ..< count {
        let index: WrappedIndex<2> = [offset, input[offset]]
        result &+= index[0] &+ index[1]
    }
    return result
}

@_silgen_name("index_alias_loop")
public func aliasLoop(_ input: UnsafePointer<Int>, _ count: Int) -> Int {
    var result = 0
    for offset in 0 ..< count {
        let index: InlineArray<2, Int> = [offset, input[offset]]
        result &+= index[0] &+ index[1]
    }
    return result
}
