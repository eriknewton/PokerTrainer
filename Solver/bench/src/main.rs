//! Usage: solver-bench <flop|turn|river> <wide|narrow|tiny> <compressed: 0|1> <target % of pot> [threads]
fn main() {
    let args: Vec<String> = std::env::args().collect();
    let street = args.get(1).map(String::as_str).unwrap_or("river");
    let tree = args.get(2).map(String::as_str).unwrap_or("narrow");
    let compressed = args.get(3).map(String::as_str).unwrap_or("0") == "1";
    let target: f32 = args.get(4).and_then(|s| s.parse().ok()).unwrap_or(1.0);
    let threads: usize = args.get(5).and_then(|s| s.parse().ok()).unwrap_or(2);
    println!(
        "{}",
        solver_bench::run(street, tree, compressed, target, threads)
    );
}
