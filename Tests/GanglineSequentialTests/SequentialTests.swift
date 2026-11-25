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
        await test.check(.sequential(),
                         configuration: BackendConformanceConfiguration(seed: 0x5EED))
    }

    @Test func visitsIndexesInRowMajorOrder() {
        let seen = Mutex<[Int]>([])

        Seq<Never>.parallelFor(Shape(2, 3)) { ix in
            seen.withLock { $0.append(ix[0] * 10 + ix[1]) }
        }

        #expect(seen.withLock { $0 } == [0, 1, 2, 10, 11, 12])
    }

    @Test func visitsVolumeInRowMajorOrder() {
        let seen = Mutex<[Index<3>]>([])

        Seq<Never>.parallelFor(Shape(2, 3, 4)) { index in
            seen.withLock { $0.append(index) }
        }

        let expected = (0 ..< 2).flatMap { first in
            (0 ..< 3).flatMap { middle in
                (0 ..< 4).map { Index(first, middle, $0) }
            }
        }
        #expect(seen.withLock { $0 } == expected)
    }

    @Test func completesCancelledTaskWithoutShieldingBodies() async {
        let (wasCancelled, visits, cancelledVisits) = await Task.detached {
            withUnsafeCurrentTask { task in
                task?.cancel()
            }

            let visits = Mutex(0)
            let cancelledVisits = Mutex(0)
            Seq<Never>.parallelFor(Shape(4)) { _ in
                visits.withLock { $0 += 1 }
                if Task.isCancelled {
                    cancelledVisits.withLock { $0 += 1 }
                }
            }
            return (Task.isCancelled, visits.withLock { $0 }, cancelledVisits.withLock { $0 })
        }.value

        #expect(wasCancelled)
        #expect(visits == 4)
        #expect(cancelledVisits == 4)
    }

    @Test func reportsCancellationThrownByBody() async {
        await #expect(throws: CancellationError.self) {
            try await Task.detached { () throws in
                withUnsafeCurrentTask { $0?.cancel() }
                try Seq<CancellationError>.parallelFor(Shape(4)) { _ throws(CancellationError) in
                    if Task.isCancelled {
                        throw CancellationError()
                    }
                }
            }.value
        }
    }

    @Test func stopsAtFirstBodyFailure() {
        let seen = Mutex<[Int]>([])

        #expect(throws: SequentialFailure.stopped(2)) {
            try Seq<SequentialFailure>.parallelFor(Shape(5)) { (ix: Index<1>) throws(SequentialFailure) in
                seen.withLock { $0.append(ix[0]) }
                if ix[0] == 2 {
                    throw .stopped(ix[0])
                }
            }
        }

        #expect(seen.withLock { $0 } == [0, 1, 2])
    }
}
