#!/bin/sh
# Build yupei-zramd natively on the tablet (Debian 13 ARM64, Rust in /root).
set -eu
cd "$(dirname "$0")/yupei-zramd"
export HOME="${HOME:-/root}"
export CARGO_HOME="${CARGO_HOME:-/root/.cargo}"
export RUSTUP_HOME="${RUSTUP_HOME:-/root/.rustup}"
export PATH="/root/.cargo/bin:$PATH"
rustc --version
cargo --version
cargo build --release --locked
bin=target/release/yupei-zramd
file "$bin"
sha256sum "$bin"
./"$bin" --version
