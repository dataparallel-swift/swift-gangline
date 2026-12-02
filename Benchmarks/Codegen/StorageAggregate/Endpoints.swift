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

public struct Source<let Rank: Int, Failure: Error, Element> {
    public let shape: InlineArray<Rank, Int>
    #if CACHED_SIZE
        public let size: Int
    #endif
    public let produce: (InlineArray<Rank, Int>) throws(Failure) -> Element

    @inlinable
    public init(_ shape: InlineArray<Rank, Int>, _ buffer: UnsafeBufferPointer<Element>) {
        self.shape = shape
        #if CACHED_SIZE
            self.size = buffer.count
        #endif
        self.produce = { buffer[$0[0] &* shape[1] &+ $0[1]] }
    }
}

public struct Sink<let Rank: Int, Failure: Error, Element> {
    public let shape: InlineArray<Rank, Int>
    #if CACHED_SIZE
        public let size: Int
    #endif
    public let consume: (InlineArray<Rank, Int>, Element) throws(Failure) -> Void

    @inlinable
    public init(_ shape: InlineArray<Rank, Int>, _ buffer: UnsafeMutableBufferPointer<Element>) {
        self.shape = shape
        #if CACHED_SIZE
            self.size = buffer.count
        #endif
        self.consume = { index, value in buffer[index[0] &* shape[1] &+ index[1]] = value }
    }
}

public struct Endpoints<let Rank: Int, Element> {
    public let source: Source<Rank, Never, Element>
    public let sink: Sink<Rank, Never, Element>

    @inlinable
    @inline(__always)
    public init(_ shape: InlineArray<Rank, Int>, _ buffer: UnsafeMutableBufferPointer<Element>) {
        source = Source(shape, UnsafeBufferPointer(buffer))
        sink = Sink(shape, buffer)
    }
}

@inlinable
public func drain<let Rank: Int, Failure: Error>(_ sink: Sink<Rank, Failure, Int>) throws(Failure) {
    #if CACHED_SIZE
        guard sink.size > 0 else { return }
    #endif
    try visit(sink.shape) { index throws(Failure) in
        try sink.consume(index, index[0] &+ 1)
    }
}

@inlinable
public func visit<let Rank: Int, Failure: Error>(
    _ shape: InlineArray<Rank, Int>, _ body: @escaping (InlineArray<Rank, Int>) throws(Failure) -> Void
) throws(Failure) {
    var index = InlineArray<Rank, Int>(repeating: 0)
    for row in 0 ..< shape[0] {
        index[0] = row
        for column in 0 ..< shape[1] {
            index[1] = column
            try body(index)
        }
    }
}
