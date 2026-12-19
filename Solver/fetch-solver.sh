#!/bin/sh
# Download the calculation engine this project builds on, at the exact version it was tested with.
#
# The engine (postflop-solver, by Wataru Inariba, AGPL-3.0-or-later) is not kept in this repository.
# Failure mode: without it `cargo build` in endgame/ stops with "failed to read .../postflop-solver/Cargo.toml",
# and `swift build` stops with a missing binary target because the packaged library was never built.
set -eu
cd "$(dirname "$0")"

# Must match the commit named in Solver/README.md. Upstream development is suspended, so this does not move;
# pinning it means a later change to that repository cannot silently change what gets built here.
PINNED_COMMIT=9d1509fe5077d019825f833eed04b16d342dfda1
SOURCE=https://github.com/b-inary/postflop-solver.git

if [ ! -d postflop-solver/.git ]; then
    git clone "$SOURCE" postflop-solver
fi
git -C postflop-solver checkout --quiet --detach "$PINNED_COMMIT"

actual=$(git -C postflop-solver rev-parse HEAD)
if [ "$actual" != "$PINNED_COMMIT" ]; then
    echo "postflop-solver is at $actual, expected $PINNED_COMMIT" >&2
    exit 1
fi
if [ -n "$(git -C postflop-solver status --porcelain)" ]; then
    echo "postflop-solver has local changes; this project expects the engine source unmodified" >&2
    exit 1
fi
echo "postflop-solver ready at $PINNED_COMMIT"
