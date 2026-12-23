//! `spimulator-session COMMANDS`: run session commands from a file and print
//! each answer as a line of JSON.
//!
//! The Python port's `python3 -m spimulator_gui.trace` does the same, and
//! `port/harness/compare_sessions.py` compares the two.  The commands are in
//! a file because the simulated program reads stdin.

use std::process::ExitCode;

use spimulator::json::Json;
use spimulator::machine::install_panic_hook;
use spimulator::session::Session;

/// Run the commands in the file the command line names.
fn main() -> ExitCode {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let [path]: &[String] = arguments.as_slice() else {
        eprintln!("usage: spimulator-session COMMANDS");
        return ExitCode::from(2);
    };
    let commands: String = match std::fs::read_to_string(path) {
        Ok(commands) => commands,
        Err(error) => {
            eprintln!("{path}: {error}");
            return ExitCode::from(2);
        }
    };
    install_panic_hook();
    let mut session: Session = match Session::new() {
        Ok(session) => session,
        Err(error) => {
            eprintln!("spimulator-session: {error}");
            return ExitCode::from(1);
        }
    };
    for line in commands.lines() {
        let answer: Json = session
            .command(line)
            .unwrap_or_else(|_: String| Json::Object(vec![("error", Json::from(line))]));
        println!("{answer}");
    }
    ExitCode::SUCCESS
}
