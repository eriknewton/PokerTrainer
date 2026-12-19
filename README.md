# Poker Trainer

A calm Texas hold 'em trainer for the iPhone. You sit at a six-seat table against five computer opponents—each with its own style—in cash games or single-table tournaments, with live odds, solver-backed turn and river EV checks, eight spaced-repetition drills, and step-by-step hand replay. Play chips only. No accounts, no ads, and offline by default (an optional bring-your-own-key Claude chat coach is built in).

<p>
  <img src="docs/screens/setup.png" width="240" alt="Setup screen: choose the table, opponents, buy-in, timer and coaching">
  <img src="docs/screens/table.png" width="240" alt="Table screen during a hand">
  <img src="docs/screens/coach.png" width="240" alt="Coach screen after a decision">
</p>

It is a personal project, shared as source. It is not on the App Store. To use it you build it yourself and install it on your own phone.

## What it does

- **Full hands at a rotating table.** Six seats, cash games or single-table tournaments with rising blinds and payout tracking, dead-button rules, stack-in-BB toggle, fast table pace, skip-to-next-hand after folding, and an optional decision timer.
- **Opponents with habits and Pros.** Ten styles—five classic (solid, aggressive, calls a lot, cautious, wild) plus five Pros (Bully, Reader, Relentless, Trapper, Needler) who track your recency-weighted habits and attack leaks—across four ready-made tables: Mixed, Low stakes, Strongest, and Pros.
- **A coach that explains—and checks EV.** Each decision gets a verdict, plain-English reasoning, what would change the answer, one rule of thumb, and—on heads-up turn and river spots—an on-device solver check showing exact EV loss in big blinds and solver frequencies. Choose between Plain English, Club regular, and Advanced coaching depth.
- **Live numbers and Ask the Coach.** Live outs, chance to win, price to call, and an expandable action ticker at the table. Ask the Coach works offline with instant structured Q&A ("Why this grade?", "What beats me?", "What are my outs?", "What if I bet bigger?") or with your own optional Anthropic API key.
- **Starting-hand charts & 8 spaced-repetition drills.** Starting-hand charts for every seat plus eight drills: Price to call, Chance to win, Call or fold, Starting hand spots, Short-stack tournament, Flop betting, River decisions, and Replay your mistakes—with per-skill mastery and review scheduling.
- **History, Hand Replay, and long-term Patterns.** Filterable hand history with step-by-step Hand Replay, winrate in BB/100, leaks ranked by total EV lost, one-tap "Practice this leak" navigation into matching drills, and a play-chip bankroll tracked in buy-ins.

## How strong are the opponents

Be clear about what this is. The opponents combine hand-tuned preflop/flop strategies with an on-device endgame solver. They are strong practice, and they are not a full preflop-to-river GTO engine.

At the Strongest and Pros tables, whenever a hand is heads-up on the turn or river against a "Strong" opponent, that opponent solves the spot on the phone using [postflop-solver](https://github.com/b-inary/postflop-solver) (with Pros applying light persona and opponent-read tilts to solver-approved mixed actions). On Apple Silicon / iPhone 17 Pro, a turn spot solves in ~0.3–0.8 seconds median and a river spot in ~5 ms.

Limits you should know:

- The flop is never solved (it takes 15 seconds or more on a phone), and nothing is solved with three or more players in the hand. In those cases, and whenever a solve fails or is cancelled, the opponent plays its rule-based policy.
- The solve starts from inferred preflop and aggressive flop ranges rather than a full game tree from preflop.
- On heads-up turn and river decisions, the coach runs the on-device solver asynchronously to report exact EV loss in big blinds; preflop, flop, and multiway coaching uses modernized 6-max ranges, SPR, position, board texture, and tournament ICM/short-stack heuristics.
- The starting-hand charts are teaching defaults written for this project. They are not solver output.
- In the iOS Simulator the solver is replaced by a stand-in unless you install the Rust simulator target (see below), so Strong opponents play their rule-based policy there.

## Privacy

The app runs completely offline by default, has no accounts, no analytics, and no third-party SDKs beyond the local Rust solver. It stores your settings, drill progress, and local hand history on your device only.

If you optionally paste your own Anthropic API key inside **Ask the Coach**, your key is stored exclusively in this device's Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, never synced or backed up), and questions you send in that chat are sent directly to `https://api.anthropic.com/v1/messages` with a plain-text summary of the current hand (never hidden opponent cards). Without a key, **Ask the Coach** stays 100% offline using local structured Q&A. Deleting the app removes all local data.

## Build it

You need a Mac with Xcode 26 or later and Rust 1.95 or later with the iOS target:

```sh
rustup target add aarch64-apple-ios
```

Then, from the repository root:

```sh
sh Solver/fetch-solver.sh
(cd Solver/endgame && cargo fetch)
sh Solver/endgame/build-xcframework.sh
swift test
```

The first line downloads the solver at the exact commit this project was tested with. The third builds it for the Mac and the iPhone and packs it where the Swift package expects it. If you skip these, `swift build` stops with a missing binary target. `swift test` takes a few minutes and runs 256 Swift tests across `PokerCoreTests`, `PokerUITests`, and `PokerSolverTests`, including a 60-hand session against the real native solver.

To have the real solver in the simulator as well, run `rustup target add aarch64-apple-ios-sim` before the third line. The simulator build is for Apple-silicon Macs only; the packaged library has no Intel simulator slice.

### Install on your iPhone

1. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and put in your own Apple developer team and a bundle identifier of your own. Git ignores that file.
2. Open `PokerTrainer.xcodeproj`, choose your phone, and run the `PokerTrainer` scheme in the Release configuration. A Debug build works, but the opponents think visibly slower.

With a free Apple ID the app stops opening after seven days and has to be installed again. A paid developer membership makes that a year.

## How the code is laid out

| Path | What is there |
|---|---|
| `Sources/PokerCore` | Cards, hand evaluation, the table engine, opponent policies, the coach, and the Swift half of the solver contract. No UI. |
| `Sources/PokerUI` | The game session, settings, history, and every SwiftUI screen. |
| `Sources/PokerSolver` | A thin adapter from Swift to the native solver library. |
| `App`, `PokerTrainer.xcodeproj` | The iPhone app shell. |
| `Solver/endgame` | The native library (Rust) that wraps postflop-solver behind one text-in, text-out call. |
| `Solver/PROTOCOL.md` | The contract between the Swift and Rust sides. Both sides test against the same example files in `Solver/fixtures`. |
| `Solver/README.md` | Timings on a Mac and a phone, and how they were measured. |
| `Tests` | Swift tests for all three targets. |

Style is enforced by tools: `xcrun swift-format lint --recursive Sources App Tests` for Swift (settings in `.swift-format`), and `cargo fmt --check` and `cargo clippy` in `Solver/endgame`.

## Licence

Copyright (C) 2026 Erik Newton.

This program is free software: you can redistribute it and/or modify it under the terms of the GNU Affero General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. It is distributed in the hope that it will be useful, but without any warranty; see [LICENSE](LICENSE) for the full terms.

The whole project carries this licence because the app links postflop-solver, which is AGPL-3.0-or-later. The other libraries it builds on are listed in [THIRD_PARTY.md](THIRD_PARTY.md).

## Acknowledgements

postflop-solver is the work of Wataru Inariba. Its development is suspended, and this project uses it unmodified at a pinned commit.
