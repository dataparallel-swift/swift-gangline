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
import GanglineSequential
import Testing

// snippet.example

enum ValidationError: Error {
    case negative
}

func checkedValues() -> Pull<1, ValidationError, Int> {
    Pull(from: [1, -2, 3])
        .setFailureType(to: ValidationError.self)
        .map { (value: Int) throws(ValidationError) -> Int in
            guard value >= 0 else {
                throw .negative
            }
            return value * 2
        }
}

func typedFailures() async {
    do {
        _ = try await Array(checkedValues(), using: Seq.self)
    } catch {
        // error has the concrete type ValidationError
    }
}

// snippet.end

@Test
func typedFailuresExample() async {
    await typedFailures()
    await #expect(throws: ValidationError.negative) {
        let _: [Int] = try await Array(checkedValues(), using: Seq.self)
    }
}
