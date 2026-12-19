//! Reads one request from a file (or standard input) and prints the library's answer.
//! `cargo run --release --offline --example ask -- ../fixtures/example-request.txt`
use std::io::Read;

fn main() {
    let mut text = String::new();
    match std::env::args().nth(1) {
        Some(path) => text = std::fs::read_to_string(path).expect("request file"),
        None => {
            std::io::stdin()
                .read_to_string(&mut text)
                .expect("request text");
        }
    }
    print!("{}", pt_endgame::query(&text));
}
