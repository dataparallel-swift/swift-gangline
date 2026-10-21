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

/// Initialized, fixed-count test storage. Callers must separate conflicting
/// accesses; the owner only manages allocation lifetime, not synchronization.
final class TestStorage<Element>: @unchecked Sendable {
    let elements: UnsafeMutableBufferPointer<Element>

    init(repeating element: Element, count: Int) {
        elements = .allocate(capacity: count)
        elements.initialize(repeating: element)
    }

    deinit {
        elements.deinitialize()
        elements.deallocate()
    }

    var count: Int {
        elements.count
    }

    subscript(index: Int) -> Element {
        get { elements[index] }
        set { elements[index] = newValue }
    }

    func view<let Rank: Int>(shape: Shape<Rank>) -> MutableStorageView<Rank, Element> {
        precondition(shape.size == count)
        return MutableStorageView(
            source: Pull(shape: shape) { [self] index in
                elements[shape.linearize(index)]
            },
            sink: Push(shape: shape) { [self] index, element in
                elements[shape.linearize(index)] = element
            }
        )
    }
}
