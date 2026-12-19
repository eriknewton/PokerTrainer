# Evaluator measurement

Run correctness checks (Swift Testing) in both configurations:

```sh
swift test --disable-sandbox
swift test --disable-sandbox -c release
```

Run the throughput measurement alone in a release build:

```sh
POKERCORE_BENCHMARK=1 swift test --disable-sandbox -c release --filter evaluatorThroughput
```

The benchmark warms up on 10,000 seeded, randomly shuffled seven-card holdings, then
repeats that corpus 1,000 times (10,000,000 evaluations). It times the public validated
`evaluate(_:)` API, including duplicate-card checks. Shuffling, generation, and
`evaluateWithCards(_:)` display selection are outside the measurement. A printed
checksum consumes every result. The corpus is reused, so this is warm-cache evaluator
throughput, not end-to-end equity simulation speed. The benchmark is skipped in normal
correctness runs; no hardware-dependent speed assertion makes CI flaky.

The exhaustive test separately prints the elapsed time and category counts for all
2,598,960 five-card hands. Use release timing to assess evaluator performance.

`SeededGenerator.next()` is fixed SplitMix64. Seeded `Deck.shuffle(using:)` is reproducible
within the same Swift standard-library implementation; Swift may change its shuffle
algorithm across toolchain versions. Persist dealt card order for archival replays
that must survive such changes.

## Observed result

On 2026-11-13, with Apple Swift 6.3.2 in Swift 6 language mode on this ARM64 Mac:

- Debug correctness suite passed; exhaustive enumeration took 3.783 seconds.
- Release correctness suite passed; exhaustive enumeration took 0.03048 seconds.
- All 5,000 seeded seven-card holdings matched the independent subset reference.
- Release benchmark: 10,000,000 evaluations in 0.271515459 seconds, or
  **36,830,315 evaluations/second**; checksum `23023974957984`.

SwiftPM reported inaccessible user-level caches under the filesystem sandbox; builds
and Swift Testing still completed successfully. These are local Mac measurements,
not iPhone measurements or an end-to-end equity benchmark.
