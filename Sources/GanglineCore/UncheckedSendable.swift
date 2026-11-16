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

/// Borrowed buffer descriptors only: this assertion neither retains the storage
/// nor makes its elements or referenced objects safe to share. Escaping endpoints
/// rely on the caller's lifetime and aliasing obligations. Raw terminals also
/// rely on at-most-once indexed writes and the backend's full completion barrier
/// before storage is reused or released. Disjoint slots need not have disjoint
/// mutable pointees.
@usableFromInline
struct UncheckedSendable<T>: @unchecked Sendable {
    @usableFromInline
    let value: T

    @usableFromInline
    init(_ value: T) {
        self.value = value
    }
}
