//! Feasibility measurement for Phase 4: how long does one two-player spot take to solve,
//! and how much memory does it need, at the tree sizes a phone could plausibly afford?
use postflop_solver::*;
use std::fmt::Write as _;
use std::time::Instant;

/// Longest one solve may run before it is reported as unfinished.
const TIME_LIMIT_SECONDS: f64 = 180.0;
/// Iteration ceiling; the solver's own example uses 1000, these trees converge far sooner.
const MAX_ITERATIONS: u32 = 400;
/// How often the remaining gap is measured (measuring costs about one iteration).
const CHECK_EVERY: u32 = 10;

/// Solves one spot on `threads` threads and returns a plain-text report.
pub fn run(street: &str, tree: &str, compressed: bool, target_pct: f32, threads: usize) -> String {
    let pool = rayon::ThreadPoolBuilder::new()
        .num_threads(threads)
        .build()
        .unwrap();
    pool.install(|| run_here(street, tree, compressed, target_pct, threads))
}

fn run_here(street: &str, tree: &str, compressed: bool, target_pct: f32, threads: usize) -> String {
    let mut out = String::new();
    // A common spot: button opens, big blind calls. Ranges are illustrative standard ranges.
    let oop_range = "99-22,AJs-A2s,AJo-A8o,KQs-K5s,KQo-K9o,QJs-Q7s,QJo-Q9o,JTs-J7s,JTo-J9o,T9s-T7s,T9o,98s-96s,87s-85s,76s-75s,65s-64s,54s,43s";
    let ip_range = "AA-22,AKs-A2s,AKo-A4o,KQs-K4s,KQo-K8o,QJs-Q6s,QJo-Q9o,JTs-J7s,JTo-J9o,T9s-T7s,T9o,98s-96s,87s-86s,76s-75s,65s,54s";

    let (turn, river, state) = match street {
        "flop" => (NOT_DEALT, NOT_DEALT, BoardState::Flop),
        "turn" => (card_from_str("Qc").unwrap(), NOT_DEALT, BoardState::Turn),
        _ => (
            card_from_str("Qc").unwrap(),
            card_from_str("3s").unwrap(),
            BoardState::River,
        ),
    };
    let card_config = CardConfig {
        range: [oop_range.parse().unwrap(), ip_range.parse().unwrap()],
        flop: flop_from_str("Td9d6h").unwrap(),
        turn,
        river,
    };
    let sizes = match tree {
        "wide" => BetSizeOptions::try_from(("33%, 75%, a", "3x")).unwrap(),
        "narrow" => BetSizeOptions::try_from(("66%, a", "3x")).unwrap(),
        _ => BetSizeOptions::try_from(("66%", "a")).unwrap(),
    };
    // Pot and stack for a 100-big-blind game after a 2.5x open and a call
    // (5.5 big blinds in the pot, 97.5 behind), scaled by 10 so sizes stay whole numbers.
    let tree_config = TreeConfig {
        initial_state: state,
        starting_pot: 55,
        effective_stack: 975,
        rake_rate: 0.0,
        rake_cap: 0.0,
        flop_bet_sizes: [sizes.clone(), sizes.clone()],
        turn_bet_sizes: [sizes.clone(), sizes.clone()],
        river_bet_sizes: [sizes.clone(), sizes.clone()],
        turn_donk_sizes: None,
        river_donk_sizes: None,
        add_allin_threshold: 1.5,
        force_allin_threshold: 0.15,
        merging_threshold: 0.1,
    };
    let action_tree = ActionTree::new(tree_config).unwrap();
    let mut game = PostFlopGame::with_config(card_config, action_tree).unwrap();
    let (plain, small) = game.memory_usage();
    let megabyte = 1024.0 * 1024.0;
    game.allocate_memory(compressed);
    let pot = game.tree_config().starting_pot as f32;
    let target = pot * target_pct / 100.0;
    let started = Instant::now();
    let mut iterations = 0u32;
    let mut gap = f32::INFINITY;
    while iterations < MAX_ITERATIONS {
        solve_step(&game, iterations);
        iterations += 1;
        if iterations % CHECK_EVERY == 0 {
            gap = compute_exploitability(&game);
            if gap <= target {
                break;
            }
        }
        if started.elapsed().as_secs_f64() > TIME_LIMIT_SECONDS {
            break;
        }
    }
    finalize(&mut game);
    let _ = write!(out,
        "street={street} tree={tree} threads={threads} compressed={compressed} | memory {:.0} MB plain, {:.0} MB compressed | solve {:.2} s, {iterations} iterations, gap {:.2}% of pot (target {target_pct}%)",
        plain as f64 / megabyte, small as f64 / megabyte, started.elapsed().as_secs_f64(), 100.0 * gap / pot);
    out
}

/// C entry point for the phone timing app. Codes: street 0 river, 1 turn, 2 flop; tree 0 tiny, 1 narrow, 2 wide.
/// Writes a NUL-terminated report into `out` (at most `capacity` bytes).
///
/// # Safety
/// `out` must point to at least `capacity` writable bytes.
#[no_mangle]
pub unsafe extern "C" fn solver_bench_run(
    street: i32,
    tree: i32,
    compressed: i32,
    threads: i32,
    out: *mut u8,
    capacity: i32,
) {
    let street = ["river", "turn", "flop"][street.clamp(0, 2) as usize];
    let tree = ["tiny", "narrow", "wide"][tree.clamp(0, 2) as usize];
    let text = run(street, tree, compressed != 0, 1.0, threads.max(1) as usize);
    let bytes = text.as_bytes();
    let count = bytes.len().min((capacity.max(1) - 1) as usize);
    std::ptr::copy_nonoverlapping(bytes.as_ptr(), out, count);
    *out.add(count) = 0;
}
