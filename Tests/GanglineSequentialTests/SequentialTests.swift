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
import GanglineSequential
import GanglineTestKit
import Synchronization
import Testing

private enum SequentialFailure: Error, Equatable {
    case stopped(Int)
}

@Suite("Sequential backend")
struct SequentialTests {
    @Test(
        "TestKit: ",
        arguments: BackendConformanceCase.allCases
    )
    func backendConformance(test: BackendConformanceCase) async {
        await test.check(
            Seq.self,
            configuration: BackendConformanceConfiguration(seed: 0x5EED)
        )
    }

    @Test func visitsIndexesInRowMajorOrder() async throws {
        let seen = Mutex<[Int]>([])

        try await Seq.parallelFor(Shape<2>([2, 3])) { ix in
            seen.withLock { $0.append(ix[0] * 10 + ix[1]) }
        }

        #expect(seen.withLock { $0 } == [0, 1, 2, 10, 11, 12])
    }

    @Test func ignoresTaskCancellation() async throws {
        let (wasCancelled, visits) = try await Task.detached { () async throws -> (Bool, Int) in
            withUnsafeCurrentTask { task in
                task?.cancel()
            }

            let visits = Mutex(0)
            try await Seq.parallelFor(Shape<1>([4])) { _ in
                visits.withLock { $0 += 1 }
            }
            return (Task.isCancelled, visits.withLock { $0 })
        }.value

        #expect(wasCancelled)
        #expect(visits == 4)
    }

    @Test func stopsAtFirstBodyFailure() async {
        let seen = Mutex<[Int]>([])

        await #expect(throws: ExecutionError<SequentialFailure, Never>.body(.stopped(2))) {
            try await Seq.parallelFor(Shape<1>([5])) { (ix: Index<1>) throws(SequentialFailure) in
                seen.withLock { $0.append(ix[0]) }
                if ix[0] == 2 {
                    throw .stopped(ix[0])
                }
            }
        }

        #expect(seen.withLock { $0 } == [0, 1, 2])
    }
}
