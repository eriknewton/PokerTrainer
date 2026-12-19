# The solver: measurements and how it is used

`postflop-solver/` is a download of https://github.com/b-inary/postflop-solver at commit `9d1509f` (2023-10-01, AGPL-3.0-or-later, development suspended by its author). It is not committed here; `sh fetch-solver.sh` downloads it at that commit and refuses to continue if it differs. `bench/` is our timing program (AGPL, because it links the solver).

Licence note: the whole project is AGPL-3.0-or-later because the app links this solver. See `LICENSE` and `THIRD_PARTY.md` at the repository root.

Build notes: the solver's file-saving feature (bincode) no longer builds against current crates and is switched off; one newer compiler lint is allowed in `bench/.cargo/config.toml`. The solver source is unchanged.

## Measurements on the Mac (Apple M4, limited to 2 cores, 2026-11-13)

Spot: button opens, big blind calls, 100 big blinds deep, board Td 9d 6h (Qc, 3s), solved to within 1% of the pot.

| Street | Bet choices | Time | Memory |
|---|---|---|---|
| River | one size plus all-in, or two sizes plus all-in | 0.01 s | under 1 MB |
| Turn | one size plus all-in | 1.8 s | 12 MB compressed |
| Turn | two sizes plus all-in | 7.0 s | 42 MB compressed |
| Flop | one size, raise is all-in | 65 s | 294 MB compressed |
| Flop | one size plus all-in | not finished in 185 s (4.6% of pot) | 1.4 GB compressed |

Reading: river and turn look fast enough to solve live; the flop does not. (Codex was running on the Mac during these runs, so they read slow.)

## Measurements on an iPhone 17 Pro (iOS 27.2, 2026-11-13)

Same spot and target, run by the temporary app in `PhoneBench/` (built against `bench` for `aarch64-apple-ios`, launched with `devicectl device process launch --console`, removed from the phone afterwards). The phone has 2 fast and 4 efficient cores. Thermal state at the end: nominal.

| Street | Bet choices | 2 threads | 6 threads | Memory |
|---|---|---|---|---|
| River | one or two sizes plus all-in | 0.01 s | | under 1 MB |
| Turn | one size plus all-in | 0.73 s | 0.48 s | 23 MB (12 compressed) |
| Turn | two sizes plus all-in | 3.43 s | 1.94 s | 82 MB (42 compressed) |
| Flop | one size, raise is all-in | 29.1 s | 15.5 s | 294 MB compressed |

Reading: with two players left, the phone can solve turn and river spots live (under about 2 seconds on all cores). The flop takes 15 seconds even in its crudest form, so it is not usable live. The richer flop tree (1.4 GB, unfinished after 3 minutes on the Mac) was not tried on the phone. One spot and one board were measured; other boards and wider ranges will vary.

Run: `cd bench && cargo build --release && RAYON_NUM_THREADS=2 ./target/release/solver-bench <flop|turn|river> <wide|narrow|tiny> <0|1 compressed> <target % of pot>`.

## The library the app uses (2026-11-14)

`endgame/` is the library the app links (AGPL, because it links the solver; same licence note as above). One text request in, one text response out: `PROTOCOL.md`. `fixtures/` holds the example request and response that tests on both sides load.

- Build and pack for the Mac, the iPhone and the simulator: `sh endgame/build-xcframework.sh` writes `PTEndgame.xcframework` (not in git). Failure mode: on a fresh checkout `swift build` fails with a missing binary target until this has run once.
- The simulator slice is a stand-in (`endgame/simulator-stub/`) unless the Rust target `aarch64-apple-ios-sim` is installed; the stand-in answers every request with an error, so the Strong opponent plays its ordinary rules in the simulator.
- Tests: `cd endgame && cargo test --release --offline` (library alone), `swift test --filter PokerSolverTests` (the game driving the real library).
- Ask it by hand: `cd endgame && cargo run --release --offline --example ask -- ../fixtures/example-request.txt`.
- Phone timing: `POKER_ENDGAME_REQUESTS=/path/requests.txt swift test --filter PokerSolverTests`, then `sh PhoneBench/make-recorded-requests.sh /path/requests.txt`, then build `PhoneBench/PhoneBench.xcodeproj` for your phone, install it, and launch it with the console attached: `xcrun devicectl device process launch --console --terminate-existing --device <device id> <your timing bundle identifier>` (the identifier is your `APP_BUNDLE_IDENTIFIER` from `Config/Local.xcconfig` followed by `.timing`). It prints one `BENCH` line per calculation and a summary, then `BENCH DONE`. The phone must be unlocked; a locked phone refuses the launch with "could not be, unlocked".

Mac measurements with the game's real requests (Apple M4, 60 hands at the Strongest table against a scripted player who bets arbitrary amounts): 49 decisions calculated, none fell back to ordinary rules; turn calculations median 0.5 s, longest 2.2 to 2.8 s, up to 65 MB; river calculations under 0.05 s. While the whole test suite was running in parallel, 4 of 29 turn calculations were stopped by the 4 second limit, the loosest with 2% of the pot still unresolved.

Phone measurements with the game's real requests (iPhone 17 Pro, 2026-11-14, 45 recorded calculations, 6 cores): turn median 0.82 s, nine in ten under 3.56 s, longest 3.99 s, none stopped by the 4 s limit before the 0.5% target; river longest 0.03 s; most memory 65 MB; none failed; thermal state nominal. The tuning was left as it was.
