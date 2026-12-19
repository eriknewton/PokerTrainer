# Third-party software

The Swift code uses no third-party packages. The native solver library in `Solver/endgame` links the following. Versions are pinned, with checksums, in `Solver/endgame/Cargo.lock`.

| Library | Version | Licence | Used for |
|---|---|---|---|
| [postflop-solver](https://github.com/b-inary/postflop-solver) by Wataru Inariba | commit `9d1509f` | AGPL-3.0-or-later | Solving turn and river spots |
| rayon, rayon-core | 1.12.0, 1.13.0 | MIT OR Apache-2.0 | Running the solve on several cores |
| crossbeam-deque, crossbeam-epoch, crossbeam-utils | 0.8.8, 0.9.21, 0.8.23 | MIT OR Apache-2.0 | Used by rayon |
| either | 1.19.0 | MIT OR Apache-2.0 | Used by rayon |
| once_cell | 1.21.4 | MIT OR Apache-2.0 | Used by postflop-solver |
| regex, regex-automata, regex-syntax | 1.13.1, 0.4.18, 0.8.11 | MIT OR Apache-2.0 | Reading bet sizes, in postflop-solver |
| aho-corasick, memchr | 1.1.5, 2.8.3 | Unlicense OR MIT | Used by regex |

postflop-solver is not copied into this repository. `Solver/fetch-solver.sh` downloads it at the pinned commit, and it is built unmodified.

The lock file also names libraries that are not compiled into the app (they belong to features of postflop-solver that this project switches off).
