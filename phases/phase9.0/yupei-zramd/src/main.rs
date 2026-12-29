mod cli;
mod config;
mod daemon;
mod damon;
mod metrics;
mod util;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let rc = cli::run(&args);
    std::process::exit(rc);
}
