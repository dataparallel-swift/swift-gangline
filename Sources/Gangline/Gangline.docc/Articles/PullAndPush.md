# Pull and Push

Understand the source and sink representations that make Gangline pipelines
fusible.

## Overview

Gangline describes both sides of an array-shaped computation with a shape and
an index-local function:

```swift
Pull<Rank, Failure, Element>
    = Shape<Rank>
    + (Index<Rank>) throws(Failure) -> Element

Push<Rank, Failure, Element>
    = Shape<Rank>
    + (Index<Rank>, Element) throws(Failure) -> Void
```

A `Pull` is a source. Given an index, it produces an element. A `Push` is a
sink. Given an index and element, it consumes that element. Creating either
value only describes work; no pipeline is driven until a terminal operation
invokes a backend.

![Pull map composes after a producer while Push contramap composes before a consumer.](gangline-pointwise-duality.svg)

### Pull Sources Are Re-readable

A `Pull` is not memoized. Producing the same index twice invokes its producer
twice, so separately consuming two projections of an expensive tuple source can
repeat the original work. Keep related values tupled through ``zip(_:_:)`` and
consume them together when they must be computed only once.

### Push Sinks Express Effects

A `Push` can write storage, discard values, validate inputs, or route them into
other sinks. Under a parallel backend, independent indexes may be consumed
concurrently. A sink must therefore use disjoint state or an effect that is
otherwise safe for the selected backend.

### Element Transforms Are Dual

`Pull.map(_:)` transforms values after a source produces them.
`Push.contramap(_:)` transforms incoming values before a sink consumes them.
Both retain the same index domain and typed failure.

Source `zip` requests several sources at the same index and returns a tuple.
Sink ``contrazip(_:_:)`` accepts a tuple and routes its components to several
sinks. `Push.alongside(_:)` sends the same value to two sinks.

![Zip joins source values, while contrazip splits tuple components and alongside duplicates a value.](gangline-branching.svg)

Multi-source and multi-sink operations evaluate their branches from left to
right at each index. When an earlier branch throws, later branches are not
invoked for that element.

## Topics

### Source Operations

- ``Pull/map(_:)``
- ``zip(_:_:)``
- ``zip(_:_:_:)``

### Sink Operations

- ``Push/contramap(_:)``
- ``Push/contramap(with:_:)``
- ``contrazip(_:_:)``
- ``contrazip(_:_:_:)``

## See Also

- <doc:CombinatorReference>
- <doc:FusionAndExecution>
