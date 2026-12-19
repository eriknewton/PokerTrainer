//! Endgame query library for Poker Trainer.
//!
//! One text request in, one text response out; the contract is `Solver/PROTOCOL.md` (version 1)
//! and must match `Sources/PokerCore/Endgame*.swift`. The example files in `Solver/fixtures/`
//! are loaded by tests on both sides.
//!
//! The library never receives a player's actual cards: both players are lists of possible hands.
use postflop_solver::*;
use std::collections::BTreeMap;
use std::ffi::{c_char, CStr};
use std::fmt::Write as _;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::Instant;

/// The protocol version this library reads and writes.
const VERSION: &str = "1";
/// A hand whose current weight is below this is left out of `first` and `second` (PROTOCOL.md).
const MINIMUM_LISTED_WEIGHT: f32 = 0.0001;
/// How often the remaining gap is measured; measuring costs about one round.
const CHECK_EVERY: u32 = 10;
/// A tree larger than this uses the solver's 16-bit storage, which halves memory at a small
/// cost in precision. 64 MB keeps a turn solve comfortably inside an iPhone app's budget.
const COMPRESS_ABOVE_BYTES: u64 = 64 * 1024 * 1024;
/// Refuse a tree whose compressed size exceeds this; the caller falls back to its ordinary rules.
const MAXIMUM_BYTES: u64 = 600 * 1024 * 1024;
const BYTES_PER_MEGABYTE: f64 = 1024.0 * 1024.0;
const PERCENT: f32 = 100.0;
/// The solver's standard thresholds for adding, forcing and merging all-in sizes.
const ADD_ALLIN_THRESHOLD: f64 = 1.5;
const FORCE_ALLIN_THRESHOLD: f64 = 0.15;
const MERGING_THRESHOLD: f64 = 0.1;

/// Two-card hands with the weight each carries (above 0, at most 1).
type WeightedHands = Vec<((Card, Card), f32)>;

/// One action of the street's line, as written in the request.
#[derive(Clone, Copy, Debug, PartialEq)]
enum Token {
    Fold,
    Check,
    Call,
    Bet(i32),
    RaiseTo(i32),
}

struct Request {
    board: Vec<Card>,
    pot: i32,
    stack: i32,
    hands: [WeightedHands; 2],
    line: Vec<Token>,
    turn_sizes: (String, String),
    turn_donk: Option<String>,
    river_sizes: (String, String),
    target_percent: f32,
    iterations: u32,
    seconds: f64,
    threads: usize,
    /// Everything that defines the solve except the line: two requests with the same key
    /// are questions about the same spot.
    key: String,
}

/// A finished solve, kept so that further questions about the same spot cost nothing.
struct Solved {
    key: String,
    game: PostFlopGame,
    seconds: f64,
    iterations: u32,
    gap_percent: f32,
    megabytes: f64,
}

/// Board cards on the turn; a river board has one more. Must match `board` in PROTOCOL.md.
const TURN_BOARD_CARDS: usize = 4;
const RIVER_BOARD_CARDS: usize = 5;
/// One kept solve per street: [turn, river]. On the river the caller first asks about the
/// completed turn (to learn each player's hands) and then about the river, at every decision;
/// a single slot would make each of those questions evict the other and solve again.
const KEPT_SOLVES: usize = 2;
static LAST: Mutex<[Option<Solved>; KEPT_SOLVES]> = Mutex::new([None, None]);
static POOL: Mutex<Option<(usize, rayon::ThreadPool)>> = Mutex::new(None);
static CANCELLED: AtomicBool = AtomicBool::new(false);

fn parse_hand(text: &str) -> Result<(Card, Card), String> {
    let mut chars = text.chars();
    let first = card_from_chars(&mut chars)?;
    let second = card_from_chars(&mut chars)?;
    if chars.next().is_some() || first == second {
        return Err(format!("not a two-card hand: {text}"));
    }
    Ok((first, second))
}

fn parse_hands(text: &str, board: &[Card]) -> Result<WeightedHands, String> {
    let mut hands = Vec::new();
    for item in text.split(',').filter(|item| !item.is_empty()) {
        let (cards, weight) = item
            .split_once(':')
            .ok_or_else(|| format!("hand without weight: {item}"))?;
        let hand = parse_hand(cards)?;
        let weight: f32 = weight.parse().map_err(|_| format!("bad weight: {item}"))?;
        if !(weight > 0.0 && weight <= 1.0) {
            return Err(format!("weight out of bounds: {item}"));
        }
        // PROTOCOL.md: a hand that shares a card with the board is ignored, not an error.
        if board.contains(&hand.0) || board.contains(&hand.1) {
            continue;
        }
        hands.push((hand, weight));
    }
    if hands.is_empty() {
        return Err("empty hand list".to_string());
    }
    Ok(hands)
}

fn parse_line(text: &str, stack: i32) -> Result<Vec<Token>, String> {
    let mut line = Vec::new();
    for item in text.split(',').filter(|item| !item.is_empty()) {
        let amount = |digits: &str| -> Result<i32, String> {
            let value: i32 = digits.parse().map_err(|_| format!("bad amount: {item}"))?;
            if value <= 0 {
                return Err(format!("bad amount: {item}"));
            }
            // PROTOCOL.md: amounts never exceed the smaller stack; a larger one is the same all-in.
            Ok(value.min(stack))
        };
        line.push(match item.as_bytes()[0] {
            b'f' if item.len() == 1 => Token::Fold,
            b'x' if item.len() == 1 => Token::Check,
            b'c' if item.len() == 1 => Token::Call,
            b'b' => Token::Bet(amount(&item[1..])?),
            b'r' => Token::RaiseTo(amount(&item[1..])?),
            _ => return Err(format!("unknown action: {item}")),
        });
    }
    Ok(line)
}

fn parse(text: &str) -> Result<Request, String> {
    let mut values = BTreeMap::new();
    for row in text.lines() {
        if let Some((key, value)) = row.split_once('=') {
            values.insert(key.trim(), value.trim());
        }
    }
    let required = |key: &str| {
        values
            .get(key)
            .copied()
            .ok_or_else(|| format!("missing {key}"))
    };
    let number = |key: &str| -> Result<f64, String> {
        let value = required(key)?
            .parse::<f64>()
            .map_err(|_| format!("bad number for {key}"))?;
        if !value.is_finite() {
            return Err(format!("non-finite number for {key}"));
        }
        Ok(value)
    };
    let integer_i32 = |key: &str| -> Result<i32, String> {
        required(key)?
            .parse::<i32>()
            .map_err(|_| format!("bad integer for {key}"))
    };
    let integer_u32 = |key: &str| -> Result<u32, String> {
        required(key)?
            .parse::<u32>()
            .map_err(|_| format!("bad integer for {key}"))
    };
    if required("version")? != VERSION {
        return Err("unsupported version".to_string());
    }
    let board_text = required("board")?;
    let mut board = Vec::new();
    let mut chars = board_text.chars().peekable();
    while chars.peek().is_some() {
        let card = card_from_chars(&mut chars)?;
        if board.contains(&card) {
            return Err("repeated board card".to_string());
        }
        board.push(card);
    }
    // 4 cards is the turn, 5 the river; the flop is too large to solve on a phone (Solver/README.md).
    if board.len() != TURN_BOARD_CARDS && board.len() != RIVER_BOARD_CARDS {
        return Err("board must have 4 or 5 cards".to_string());
    }
    let pot = integer_i32("pot")?;
    let stack = integer_i32("stack")?;
    if pot <= 0 || stack <= 0 {
        return Err("pot and stack must be above zero".to_string());
    }
    let target_percent = number("target")? as f32;
    if !(target_percent.is_finite() && target_percent >= 0.0) {
        return Err("target must be non-negative".to_string());
    }
    let iterations = integer_u32("iterations")?;
    let seconds = number("seconds")?;
    if !(seconds.is_finite() && seconds > 0.0) {
        return Err("seconds must be above zero".to_string());
    }
    let threads = match values.get("threads").copied() {
        Some(raw) if !raw.is_empty() => raw
            .parse::<usize>()
            .map_err(|_| "bad integer for threads".to_string())?,
        _ => 0,
    };
    let sizes = |bet: &str, raise: &str| -> (String, String) {
        (
            values.get(bet).copied().unwrap_or("").to_string(),
            values.get(raise).copied().unwrap_or("").to_string(),
        )
    };
    let turn_donk = values
        .get("turndonk")
        .copied()
        .filter(|value| !value.is_empty())
        .map(str::to_string);
    // Exclude runtime-budget and line keys from cache identity so equivalent spots reuse solves.
    let key = values
        .iter()
        .filter(|(key, _)| !matches!(**key, "line" | "seconds" | "threads"))
        .map(|(key, value)| format!("{key}={value}"))
        .collect::<Vec<_>>()
        .join("\n");
    Ok(Request {
        hands: [
            parse_hands(required("first")?, &board)?,
            parse_hands(required("second")?, &board)?,
        ],
        line: parse_line(values.get("line").copied().unwrap_or(""), stack)?,
        turn_sizes: sizes("turnbet", "turnraise"),
        turn_donk,
        river_sizes: sizes("riverbet", "riverraise"),
        target_percent,
        iterations,
        seconds,
        threads,
        board,
        pot,
        stack,
        key,
    })
}

/// The tree's action for a token, if the tree offers it at this point.
/// A bet or raise of the whole smaller stack is the tree's all-in whatever the token said.
fn matching(available: &[Action], token: Token) -> Option<Action> {
    available
        .iter()
        .copied()
        .find(|action| match (token, *action) {
            (Token::Fold, Action::Fold)
            | (Token::Check, Action::Check)
            | (Token::Call, Action::Call) => true,
            (Token::Bet(amount), Action::Bet(offered)) => amount == offered,
            (Token::RaiseTo(amount), Action::Raise(offered)) => amount == offered,
            (Token::Bet(amount) | Token::RaiseTo(amount), Action::AllIn(offered)) => {
                amount >= offered
            }
            _ => false,
        })
}

/// Builds the standard tree, then makes it fit what was actually done: where `line` holds a bet
/// or raise of an amount the tree does not offer, that amount is added exactly and becomes the
/// only bet or raise at that point.
///
/// Why the other sizes are removed there: if they stayed, the calculation could decide that
/// nobody ever bets the unusual amount, leaving no hands at all for the player who just did.
/// With one size, every hand that bets at that point bets this amount, so the response to it is
/// worked out against real hands. (PROTOCOL.md, "Any bet or raise in `line`".)
fn build_tree(request: &Request) -> Result<ActionTree, String> {
    let options = |sizes: &(String, String)| -> Result<BetSizeOptions, String> {
        BetSizeOptions::try_from((sizes.0.as_str(), sizes.1.as_str()))
    };
    let turn = options(&request.turn_sizes)?;
    let turn_donk = match request.turn_donk.as_deref() {
        Some(sizes) => Some(DonkSizeOptions::try_from(sizes)?),
        None => None,
    };
    let river = options(&request.river_sizes)?;
    let river_board = request.board.len() == RIVER_BOARD_CARDS;
    let config = TreeConfig {
        initial_state: if river_board {
            BoardState::River
        } else {
            BoardState::Turn
        },
        starting_pot: request.pot,
        effective_stack: request.stack,
        rake_rate: 0.0,
        rake_cap: 0.0,
        flop_bet_sizes: [turn.clone(), turn.clone()],
        turn_bet_sizes: [turn.clone(), turn],
        river_bet_sizes: [river.clone(), river],
        turn_donk_sizes: turn_donk,
        river_donk_sizes: None,
        add_allin_threshold: ADD_ALLIN_THRESHOLD,
        force_allin_threshold: FORCE_ALLIN_THRESHOLD,
        merging_threshold: MERGING_THRESHOLD,
    };
    let mut tree = ActionTree::new(config)?;
    for token in &request.line {
        if tree.is_terminal_node() || tree.is_chance_node() {
            return Err("line continues after the street is complete".to_string());
        }
        let action = match matching(tree.available_actions(), *token) {
            Some(action) => action,
            None => {
                let wanted = match *token {
                    Token::Bet(amount) => Action::Bet(amount),
                    Token::RaiseTo(amount) => Action::Raise(amount),
                    _ => return Err(format!("action not possible here: {token:?}")),
                };
                tree.add_action(wanted)?;
                let added = matching(tree.available_actions(), *token)
                    .ok_or_else(|| "added action not found".to_string())?;
                let others: Vec<Action> = tree
                    .available_actions()
                    .iter()
                    .copied()
                    .filter(|action| {
                        *action != added
                            && matches!(
                                action,
                                Action::Bet(_) | Action::Raise(_) | Action::AllIn(_)
                            )
                    })
                    .collect();
                for other in others {
                    tree.remove_action(other)?;
                }
                added
            }
        };
        tree.play(action)?;
    }
    tree.back_to_root();
    if !tree.invalid_terminals().is_empty() {
        return Err("tree has an unfinished line".to_string());
    }
    Ok(tree)
}

fn solve_spot(request: &Request) -> Result<Solved, String> {
    let tree = build_tree(request)?;
    let range = |hands: &[((Card, Card), f32)]| -> Result<Range, String> {
        let cards: Vec<(Card, Card)> = hands.iter().map(|hand| hand.0).collect();
        let weights: Vec<f32> = hands.iter().map(|hand| hand.1).collect();
        Range::from_hands_weights(&cards, &weights)
    };
    let mut flop = [request.board[0], request.board[1], request.board[2]];
    flop.sort_unstable();
    let cards = CardConfig {
        range: [range(&request.hands[0])?, range(&request.hands[1])?],
        flop,
        turn: request.board[3],
        river: request.board.get(4).copied().unwrap_or(NOT_DEALT),
    };
    let mut game = PostFlopGame::with_config(cards, tree)?;
    let (plain, small) = game.memory_usage();
    if small > MAXIMUM_BYTES {
        return Err("spot too large".to_string());
    }
    let compress = plain > COMPRESS_ABOVE_BYTES;
    game.allocate_memory(compress);
    let target = request.pot as f32 * request.target_percent / PERCENT;
    let started = Instant::now();
    let mut iterations = 0u32;
    let mut gap = f32::INFINITY;
    CANCELLED.store(false, Ordering::SeqCst);
    while iterations < request.iterations && gap > target {
        if CANCELLED.load(Ordering::Relaxed) {
            return Err("cancelled".to_string());
        }
        solve_step(&game, iterations);
        iterations += 1;
        if iterations.is_multiple_of(CHECK_EVERY) {
            gap = compute_exploitability(&game);
        }
        if started.elapsed().as_secs_f64() > request.seconds {
            break;
        }
    }
    if iterations == 0 || !iterations.is_multiple_of(CHECK_EVERY) {
        gap = compute_exploitability(&game);
    }
    finalize(&mut game);
    Ok(Solved {
        key: request.key.clone(),
        game,
        seconds: started.elapsed().as_secs_f64(),
        iterations,
        gap_percent: (PERCENT * gap / request.pot as f32).max(0.0),
        megabytes: (if compress { small } else { plain }) as f64 / BYTES_PER_MEGABYTE,
    })
}

/// Walks the solved game along the line. `Err` means the line uses an amount this tree lacks.
fn walk(game: &mut PostFlopGame, line: &[Token]) -> Result<(), String> {
    game.back_to_root();
    for token in line {
        if game.is_terminal_node() || game.is_chance_node() {
            return Err("line continues after the street is complete".to_string());
        }
        let available = game.available_actions();
        let action =
            matching(&available, *token).ok_or_else(|| "amount not in tree".to_string())?;
        let index = available
            .iter()
            .position(|offered| *offered == action)
            .unwrap();
        game.play(index);
    }
    Ok(())
}

fn number(value: f32) -> String {
    if !value.is_finite() {
        return "0".to_string();
    }
    let text = format!("{value:.4}");
    let text = text.trim_end_matches('0').trim_end_matches('.');
    if text.is_empty() || text == "-0" {
        "0".to_string()
    } else {
        text.to_string()
    }
}

fn hand_text(hand: (Card, Card)) -> String {
    format!(
        "{}{}",
        card_to_string(hand.0).unwrap(),
        card_to_string(hand.1).unwrap()
    )
}

fn describe(solved: &mut Solved, ran: bool) -> Result<String, String> {
    let game = &mut solved.game;
    let mut out = String::new();
    let _ = writeln!(out, "version={VERSION}\nstatus=ok\nsolved={}", ran as u8);
    let _ = writeln!(
        out,
        "seconds={}\niterations={}\ngap={}\nmemory={}",
        number(solved.seconds as f32),
        solved.iterations,
        number(solved.gap_percent.max(0.0)),
        number(solved.megabytes as f32)
    );
    let decision = !game.is_terminal_node() && !game.is_chance_node();
    let node = if decision {
        "decision"
    } else if game.is_chance_node() {
        "chance"
    } else {
        "terminal"
    };
    let _ = writeln!(out, "node={node}");
    for (player, name) in ["first", "second"].iter().enumerate() {
        let weights = game.weights(player);
        let listed: Vec<String> = game
            .private_cards(player)
            .iter()
            .zip(weights)
            .filter(|(_, weight)| **weight >= MINIMUM_LISTED_WEIGHT)
            .map(|(hand, weight)| format!("{}:{}", hand_text(*hand), number(*weight)))
            .collect();
        // With no hands left for a player there is nothing to play against: the line taken is one
        // the calculation gives no weight to. Say so, and let the caller play its ordinary rules.
        if decision && listed.is_empty() {
            return Err(format!("no hands left for {name} after this line"));
        }
        let _ = writeln!(out, "{name}={}", listed.join(","));
    }
    if decision {
        let player = game.current_player();
        let actions = game.available_actions();
        let tokens: Vec<String> = actions
            .iter()
            .map(|action| match action {
                Action::Fold => "f".to_string(),
                Action::Check => "x".to_string(),
                Action::Call => "c".to_string(),
                Action::Bet(amount) => format!("b{amount}"),
                Action::Raise(amount) => format!("r{amount}"),
                Action::AllIn(amount) => format!("a{amount}"),
                _ => "?".to_string(),
            })
            .collect();
        let _ = writeln!(
            out,
            "actor={}\nactions={}",
            ["first", "second"][player],
            tokens.join(",")
        );
        let strategy = game.strategy();
        game.cache_normalized_weights();
        let ev_detail = game.expected_values_detail(player);
        let hands = game.private_cards(player);
        // A row for every hand of the actor, including hands that rarely or never reach this
        // point: the caller's own hand must find a row whatever line was actually played.
        let rows: Vec<String> = hands
            .iter()
            .enumerate()
            .map(|(index, hand)| {
                let row: Vec<String> = (0..actions.len())
                    .map(|action| number(strategy[action * hands.len() + index]))
                    .collect();
                format!("{}:{}", hand_text(*hand), row.join("/"))
            })
            .collect();
        let _ = writeln!(out, "strategy={}", rows.join(";"));
        if ev_detail.len() == actions.len() * hands.len() {
            let ev_rows: Vec<String> = hands
                .iter()
                .enumerate()
                .map(|(index, hand)| {
                    let row: Vec<String> = (0..actions.len())
                        .map(|action| number(ev_detail[action * hands.len() + index]))
                        .collect();
                    format!("{}:{}", hand_text(*hand), row.join("/"))
                })
                .collect();
            let _ = writeln!(out, "ev={}", ev_rows.join(";"));
        }
    }
    Ok(out)
}

fn run_with_pool<F, T>(threads: usize, work: F) -> Result<T, String>
where
    F: FnOnce() -> Result<T, String> + Send,
    T: Send,
{
    if threads == 0 {
        return work();
    }
    let mut guard = POOL.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    let needs_new = !matches!(guard.as_ref(), Some((count, _)) if *count == threads);
    if needs_new {
        let pool = rayon::ThreadPoolBuilder::new()
            .num_threads(threads)
            .build()
            .map_err(|error| error.to_string())?;
        *guard = Some((threads, pool));
    }
    let (_, pool) = guard.as_ref().unwrap();
    pool.install(work)
}

fn answer(text: &str) -> Result<String, String> {
    let request = parse(text)?;
    let slot = request.board.len() - TURN_BOARD_CARDS;
    // Fast cache lookup under lock; never hold LAST across a multi-second solve.
    {
        let mut kept = LAST.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        if let Some(solved) = kept[slot].as_mut() {
            if solved.key == request.key && walk(&mut solved.game, &request.line).is_ok() {
                return describe(solved, false);
            }
        }
        // Free this street's stale solve before allocating the next one, leaving the other street intact.
        kept[slot] = None;
    }
    let mut solved = run_with_pool(request.threads, || solve_spot(&request))?;
    walk(&mut solved.game, &request.line)?;
    let text = describe(&mut solved, true)?;
    {
        let mut kept = LAST.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        kept[slot] = Some(solved);
    }
    Ok(text)
}

/// Requests cooperative cancellation of any currently running solve.
pub fn cancel() {
    CANCELLED.store(true, Ordering::SeqCst);
}

/// Answers one request; never panics. Every failure is a `status=error` response (PROTOCOL.md).
pub fn query(text: &str) -> String {
    let result = catch_unwind(AssertUnwindSafe(|| answer(text)));
    let failure = |message: String| {
        format!(
            "version={VERSION}\nstatus=error\nerror={}\n",
            message.replace('\n', " ")
        )
    };
    match result {
        Ok(Ok(text)) => text,
        Ok(Err(message)) => failure(message),
        Err(_) => failure("internal failure".to_string()),
    }
}

/// C entry point for cooperative cancellation; see `include/pt_endgame.h`.
#[no_mangle]
pub extern "C" fn pt_endgame_cancel() {
    cancel();
}

/// C entry point; see `include/pt_endgame.h`.
///
/// # Safety
/// `request` must be a NUL-terminated string and `out` must point to `capacity` writable bytes.
#[no_mangle]
pub unsafe extern "C" fn pt_endgame_query(
    request: *const c_char,
    out: *mut c_char,
    capacity: i32,
) -> i32 {
    let text = if request.is_null() {
        String::new()
    } else {
        CStr::from_ptr(request).to_string_lossy().into_owned()
    };
    let response = query(&text);
    let bytes = response.as_bytes();
    if !out.is_null() && capacity > 0 {
        let count = bytes.len().min((capacity - 1) as usize);
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), out as *mut u8, count);
        *out.add(count) = 0;
    }
    bytes.len() as i32
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fields(text: &str) -> BTreeMap<String, String> {
        text.lines()
            .filter_map(|row| row.split_once('='))
            .map(|(key, value)| (key.to_string(), value.to_string()))
            .collect()
    }

    fn fixture(name: &str) -> String {
        std::fs::read_to_string(format!("{}/../fixtures/{name}", env!("CARGO_MANIFEST_DIR")))
            .unwrap()
    }

    /// The library keeps one solve for the whole process, so tests that count solves must not
    /// overlap: each takes this lock and starts with nothing kept.
    static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());

    fn alone() -> std::sync::MutexGuard<'static, ()> {
        let guard = ONE_AT_A_TIME
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        *LAST.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = [None, None];
        guard
    }

    #[test]
    fn answers_the_shared_example_request_in_the_documented_shape() {
        let _alone = alone();
        let response = query(&fixture("example-request.txt"));
        let got = fields(&response);
        let example = fields(&fixture("example-response.txt"));
        // Every key of the documented example is present; values differ because this is a real solve.
        for key in example.keys() {
            assert!(got.contains_key(key), "missing {key} in {response}");
        }
        assert_eq!(got["status"], "ok");
        assert_eq!(got["node"], "decision");
        assert_eq!(got["actor"], "second");
        let actions: Vec<&str> = got["actions"].split(',').collect();
        assert_eq!(&actions[..2], ["f", "c"]);
        for row in got["strategy"].split(';') {
            let (hand, numbers) = row.split_once(':').unwrap();
            assert_eq!(hand.len(), 4);
            let total: f32 = numbers
                .split('/')
                .map(|value| value.parse::<f32>().unwrap())
                .sum();
            assert!((total - 1.0).abs() < 0.01, "{row}");
            assert_eq!(numbers.split('/').count(), actions.len());
            // Three nines cannot be beaten by any hand the bettor is listed with, so it never folds.
            if hand == "9s9d" || hand == "9d9s" {
                assert!(
                    numbers.split('/').next().unwrap().parse::<f32>().unwrap() < 0.01,
                    "{row}"
                );
            }
        }
        assert!(got["strategy"].contains("9d9s:") || got["strategy"].contains("9s9d:"));
    }

    #[test]
    fn reuses_the_solve_and_adds_an_unlisted_amount_exactly() {
        let _alone = alone();
        let base = fixture("example-request.txt");
        let first = fields(&query(&base));
        assert_eq!(first["solved"], "1");
        let again = fields(&query(&base));
        assert_eq!(again["solved"], "0");
        // 80 is not one of the offered sizes (33%, 75%, 150% of 120), so it was added exactly;
        // a raise to 217 is not offered either and forces a new solve that still contains the bet.
        assert!(
            !first["first"].is_empty(),
            "the bettor still has hands after an unlisted amount"
        );
        let raised = fields(&query(&base.replace("line=b80", "line=b80,r217")));
        assert_eq!(raised["status"], "ok");
        assert_eq!(raised["solved"], "1");
        assert_eq!(raised["actor"], "first");
        let complete = fields(&query(&base.replace("line=b80", "line=b80,c")));
        assert_eq!(complete["node"], "terminal");
        assert_eq!(complete["solved"], "0");
    }

    /// Every two-card hand made from sevens and higher: 32 cards, so 496 hands before the board
    /// removes some. Wider than any list the game sends, which makes it a fair size test.
    fn wide_hands() -> String {
        let cards: Vec<String> = "789TJQKA"
            .chars()
            .flat_map(|rank| "cdhs".chars().map(move |suit| format!("{rank}{suit}")))
            .collect();
        let mut hands = Vec::new();
        for (index, high) in cards.iter().enumerate() {
            for low in &cards[..index] {
                hands.push(format!("{high}{low}:1"));
            }
        }
        hands.join(",")
    }

    fn turn_request(line: &str) -> String {
        format!("version=1\nboard=Td9d6hQc\npot=200\nstack=900\nfirst={0}\nsecond={0}\nline={line}\nturnbet=66%\nturnraise=3x\nriverbet=33%,75%,150%\nriverraise=3x\ntarget=0.5\niterations=300\nseconds=20\n", wide_hands())
    }

    #[test]
    fn solves_a_wide_turn_spot_and_carries_both_players_hands_to_the_river() {
        let _alone = alone();
        let opening = fields(&query(&turn_request("")));
        assert_eq!(opening["status"], "ok", "{opening:?}");
        assert_eq!(opening["actor"], "first");
        println!(
            "wide turn: {} s, {} rounds, gap {} %, {} MB",
            opening["seconds"], opening["iterations"], opening["gap"], opening["memory"]
        );
        // The player's real bet (150) is not the offered size (132), so the spot is solved again with it.
        let facing = fields(&query(&turn_request("b150")));
        assert_eq!(facing["solved"], "1");
        assert_eq!(facing["actor"], "second");
        // The best possible hand on this board (king-jack, the top straight) does not fold to a bet.
        let row = facing["strategy"]
            .split(';')
            .find(|row| row.starts_with("KcJc:") || row.starts_with("JcKc:"))
            .unwrap();
        let fold: f32 = row
            .split_once(':')
            .unwrap()
            .1
            .split('/')
            .next()
            .unwrap()
            .parse()
            .unwrap();
        assert!(fold < 0.01, "{row}");
        // The complete turn line: no decision left, and each player's hands reflect what they did.
        let complete = fields(&query(&turn_request("b150,c")));
        assert_eq!(complete["solved"], "0");
        assert_eq!(complete["node"], "chance");
        assert!(!complete.contains_key("strategy"));
        let listed = |key: &str| complete[key].split(',').count();
        assert!(listed("first") > 50 && listed("second") > 50);
        // Calling a bet is not something every hand does: the caller's list has thinned.
        let weight_sum = |text: &str| -> f32 {
            text.split(',')
                .map(|item| item.split_once(':').unwrap().1.parse::<f32>().unwrap())
                .sum()
        };
        assert!(weight_sum(&complete["second"]) < 0.9 * weight_sum(&opening["second"]));
    }

    #[test]
    fn a_river_question_does_not_evict_the_turn_solve() {
        let _alone = alone();
        assert_eq!(fields(&query(&turn_request("x,x")))["solved"], "1");
        assert_eq!(
            fields(&query(&fixture("example-request.txt")))["solved"],
            "1"
        );
        assert_eq!(fields(&query(&turn_request("x,x")))["solved"], "0");
        assert_eq!(
            fields(&query(&fixture("example-request.txt")))["solved"],
            "0"
        );
    }

    #[test]
    fn malformed_requests_are_errors_not_crashes() {
        let _alone = alone();
        let base = fixture("example-request.txt");
        for text in [
            "",
            "version=1\nboard=Kc9h7d",
            "version=2",
            &base.replace("line=b80", "line=c,c"),
            &base.replace("target=0.5", "target=NaN"),
            &base.replace("seconds=4", "seconds=NaN"),
            &base.replace("pot=120", "pot=120.5"),
            &base.replace("iterations=300", "iterations=-5"),
        ] {
            assert_eq!(fields(&query(text))["status"], "error", "{text}");
        }
    }

    #[test]
    fn emits_per_action_expected_values_and_preserves_turn_cache_on_river_error() {
        let _alone = alone();
        let response = query(&fixture("example-request.txt"));
        let got = fields(&response);
        assert_eq!(got["status"], "ok");
        let ev_field = got.get("ev").expect("decision response should include ev");
        let nines_row = ev_field
            .split(';')
            .find(|row| row.starts_with("9s9d:") || row.starts_with("9d9s:"))
            .expect("9s9d row in ev");
        let evs: Vec<f32> = nines_row
            .split_once(':')
            .unwrap()
            .1
            .split('/')
            .map(|value| value.parse::<f32>().unwrap())
            .collect();
        assert_eq!(evs.len(), got["actions"].split(',').count());
        // Calling/raising with top set has far higher EV than folding.
        assert!(
            evs[1] > evs[0] + 10.0,
            "expected call EV > fold EV: {evs:?}"
        );

        // A river error must not evict a cached turn solve.
        assert_eq!(fields(&query(&turn_request("x,x")))["solved"], "1");
        assert_eq!(
            fields(&query(
                &fixture("example-request.txt").replace("line=b80", "line=c,c")
            ))["status"],
            "error"
        );
        assert_eq!(fields(&query(&turn_request("x,x")))["solved"], "0");
    }
}
