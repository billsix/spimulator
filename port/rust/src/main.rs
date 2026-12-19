//! The `spimulator-rust` command: see [`spimulator::cli`].

/// Run the engine; [`spimulator::cli::main`] ends the process with its
/// exit status.
fn main() {
    std::process::exit(spimulator::cli::main());
}
