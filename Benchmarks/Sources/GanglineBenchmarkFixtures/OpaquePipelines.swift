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

/// Builds a pointwise pipeline behind a non-inlinable module boundary.
///
/// This is intentionally unlike normal Gangline library code. The benchmark uses it to measure
/// the cost of hiding pipeline construction from the caller's optimizer invocation.
@inline(never)
public func makeOpaquePointwisePipeline(
    count: Int
) -> Pull<1, Never, Double> {
    let source = Pull(shape: Shape<1>([count])) { index in
        Double(index[0])
    }

    let doubled = source.map { $0 * 2 }
    let incremented = doubled.map { $0 + 1 }
    let squared = incremented.map { $0 * $0 }
    return squared.map { $0 - 3 }
}
