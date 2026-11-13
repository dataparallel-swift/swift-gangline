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

@inline(never)
public func crossModuleIndexSum(_ index: Index<2>) -> Int {
    index[0] &+ index[1]
}

@inline(never)
public func crossModuleScalarIndex(_ index: Index<0>) -> Int {
    index.count
}

@inline(never)
public func crossModuleVectorIndex(_ index: Index<1>) -> Int {
    index[0]
}

@inline(never)
public func crossModuleVolumeIndex(_ index: Index<3>) -> Int {
    index[0] &+ index[1] &+ index[2]
}

@inline(never)
public func makeOpaqueCodegenPipeline() -> Pull<1, Never, Double> {
    let source = Pull(shape: Shape(Int.max)) { index in
        Double(index[0])
    }
    let doubled = source.map { $0 * 2 }
    let incremented = doubled.map { $0 + 1 }
    return incremented.map { $0 * $0 }
}
