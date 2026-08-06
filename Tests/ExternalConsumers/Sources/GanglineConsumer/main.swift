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

let shape = Shape<2>([2, 3])
let source: Pull<2, Never, Int> = fill(shape: shape, repeating: 21).map { $0 * 2 }

precondition(source.shape == shape)
precondition(source.produce(at: [1, 2]) == 42)
