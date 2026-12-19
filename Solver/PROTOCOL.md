# Endgame query protocol, version 1

One text request in, one text response out. The Swift side (`Sources/PokerCore/Endgame*.swift`) writes the request and reads the response; the Rust side (`Solver/endgame`) reads the request and writes the response. Both sides must match this file; the example files in `Solver/fixtures/` are loaded by tests on both sides, so a change here that is not made on both sides fails a test.

The library answers questions about one two-player spot on the turn or the river: "these are the hands each player can hold when this street began, this is the pot and the smaller stack, these actions have been taken on this street; what now?" It solves the spot (or reuses a kept solve when the spot is the same; it keeps one for the turn and one for the river) and describes the point reached.

It never sees either player's actual cards. Hands are always a list of possibilities with weights.

## Text format

Lines separated by `\n`, each `key=value`, order free, no spaces around `=`, unknown keys ignored. A card is a rank (`2`-`9`, `T`, `J`, `Q`, `K`, `A`) then a suit (`c`, `d`, `h`, `s`): `Td`. A hand is two cards with no separator: `AsKd`. Chip amounts are whole numbers. Decimals use `.` and at most four digits after it.

## Request

| key | meaning |
|---|---|
| `version` | `1` |
| `board` | 4 cards (turn) or 5 cards (river), no separator: `Td9d6hQc` |
| `pot` | chips in the pot when this street began (above zero) |
| `stack` | the smaller of the two players' remaining chips when this street began (above zero) |
| `first` | hands of the player who acts first on this street: `AsKd:1,AsKh:0.5,...`, weights above 0 and at most 1; a hand that shares a card with the board is ignored |
| `second` | the same for the player who acts second |
| `line` | actions already taken on this street, comma separated, in order, starting with the first player and alternating; may be empty (`line=b80,r240`). `x` check, `bN` bet N chips, `rN` raise to N chips (that player's total on this street), `c` call, `f` fold. Amounts never exceed `stack`. |
| `turnbet`, `turnraise` | the bet and raise sizes offered on the turn, in the solver's notation (`66%`, `3x`, `a` for all-in, comma separated); ignored for a river board |
| `turndonk` | optional; turn donk bet sizes (same notation as `turnbet`); omitted or empty disables turn donk bets |
| `riverbet`, `riverraise` | the same for the river |
| `target` | stop when the remaining gap is at most this percent of `pot` |
| `iterations` | stop after this many rounds |
| `seconds` | stop after this much time |
| `threads` | optional; 0 or absent lets the library choose |

Any bet or raise in `line` whose amount is not among the offered sizes is added to the tree at that point, exactly, before solving, and becomes the only bet or raise offered at that point. (If the offered sizes stayed beside it, the solve could give the unusual amount no weight at all, leaving no hands for the player who just made it.)

## Response

| key | meaning |
|---|---|
| `version` | `1` |
| `status` | `ok` or `error` |
| `error` | present only with `status=error`: one line of plain text |
| `solved` | `1` if this call ran a solve, `0` if it reused the previous one |
| `seconds`, `iterations` | time and rounds of the solve that produced this answer |
| `gap` | the remaining gap of that solve, percent of `pot` |
| `memory` | megabytes that solve needed |
| `node` | `decision` (someone must act), `chance` (betting on this street is complete and another card comes), `terminal` (the hand is over: a fold, or the river betting is complete) |
| `actor` | `first` or `second`; only for `decision` |
| `actions` | only for `decision`: the choices, comma separated: `f`, `x`, `c`, `bN`, `rN`, `aN` (all-in; N is the actor's total chips on this street after it) |
| `first`, `second` | each player's hands at this point with their current weights: the starting weight times the chance that player took their actions in `line` with that hand. Hands whose weight falls below 0.0001 are left out. |
| `strategy` | only for `decision`: for every hand in the actor's starting list (including hands whose current weight has fallen below the listing threshold, so the actor's actual hand always has a row), the chance of each choice in `actions` order: `AsKd:0.1/0.9/0;AsKh:0/1/0;...` (semicolon between hands; each hand's numbers add to 1 within 0.01) |
| `ev` | optional, only for `decision`: for every hand in the actor's starting list, the expected value (in chips) of each choice in `actions` order: `AsKd:0/14.25/-3.5;...` |

## Failure

`status=error` for anything the library cannot answer: malformed text, an empty hand list, an amount that is not a legal bet at that point, a line that continues after the hand is over, or a decision reached by a line that leaves either player with no listed hands. The caller treats every error as "no answer" and plays its ordinary rules.
