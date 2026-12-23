//! The graphical teaching mode of the Rust port: step a MIPS program in a window.
//!
//! The windows are the web pages in `frontend/`.  This program gives them the
//! engine: a page sends a session command (`spimulator::session`) and gets the
//! answer, a line of JSON, back.  The Dear ImGui program in
//! `port/python/spimulator_gui` is the same thing on the Python port.
//!
//! ```text
//! spimulator-rust-gui [PROGRAM.asm ... [-- ARGUMENT ...]]
//! ```

use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::Mutex;

use spimulator::json::Json;
use spimulator::machine::install_panic_hook;
use spimulator::session::Session;
use tauri::{AppHandle, Manager, State, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

/// The explanation pages, as `tools/gen_gui_pages.py` writes them.
const PAGES: &str = include_str!("../../../gui/pages.json");

/// The example programs and how each is started, from the same tool.
const DEMOS: &str = include_str!("../../../gui/demos.json");

/// The folder the demos' file names start from, in this checkout.
const EXAMPLES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../examples/src");

/// The explanation window that every plain click uses.
const EXPLANATION: &str = "explanation";

/// A session command's answer: its JSON, or what was wrong.
type Answer = Result<String, String>;

/// Whether the engine's thread could start.
type Started = Result<(), String>;

/// Work for the engine's thread.
struct Request {
    /// The session command.
    line: String,
    /// The folder to go to first, for a program that opens files by name.
    folder: Option<PathBuf>,
    /// Where the answer goes.
    reply: Sender<Answer>,
}

/// What the commands below share.
struct Shared {
    /// The way to the engine's thread.  The engine's machine must stay on one
    /// thread, and it has the process's stdin and stdout while it runs.
    engine: Mutex<Sender<Request>>,
    /// The program and arguments of the command line, as a session command.
    first: Option<(String, PathBuf)>,
    /// The number of the next extra explanation window.
    window_number: AtomicU32,
}

impl Shared {
    /// Have the engine's thread run one command, and wait for its answer.
    fn ask(&self, line: String, folder: Option<PathBuf>) -> Answer {
        let (reply, answer): (Sender<Answer>, Receiver<Answer>) = channel();
        self.engine
            .lock()
            .map_err(|error| error.to_string())?
            .send(Request {
                line,
                folder,
                reply,
            })
            .map_err(|error| error.to_string())?;
        answer.recv().map_err(|error| error.to_string())?
    }
}

/// Serve requests until the window closes.  This is the engine's thread.
fn serve(requests: &Receiver<Request>, started: &Sender<Started>) {
    let mut session: Session = match Session::new() {
        Ok(session) => session,
        Err(error) => {
            // The receiver is waiting for exactly this message.
            let _ = started.send(Err(error.to_string()));
            return;
        }
    };
    let _ = started.send(Ok(()));
    for request in requests {
        let went: Result<(), String> = match &request.folder {
            Some(folder) => std::env::set_current_dir(folder)
                .map_err(|error: std::io::Error| format!("{}: {error}", folder.display())),
            None => Ok(()),
        };
        let answer: Answer = went.and_then(|()| {
            session
                .command(&request.line)
                .map(|value: Json| value.to_string())
        });
        // A window that has closed no longer wants its answer.
        let _ = request.reply.send(answer);
    }
}

/// The session command that loads `files` with `arguments`, and the folder of
/// the last file, where the program looks for the files it opens.
fn open_command(files: &[PathBuf], arguments: &[String]) -> Result<(String, PathBuf), String> {
    let mut words: Vec<String> = vec!["open".to_string()];
    let mut folder: PathBuf = PathBuf::from(".");
    for file in files {
        let whole: PathBuf = file
            .canonicalize()
            .map_err(|error: std::io::Error| format!("{}: {error}", file.display()))?;
        folder = whole.parent().unwrap_or(Path::new("/")).to_path_buf();
        words.push(whole.display().to_string());
    }
    words.push("--".to_string());
    words.extend(arguments.iter().cloned());
    Ok((words.join("\t"), folder))
}

/// Run a session command; the answer is its JSON.
#[tauri::command(async)]
fn session(shared: State<'_, Shared>, line: String) -> Result<String, String> {
    shared.ask(line, None)
}

/// Load a program: `demo` says that its files are named from the examples.
#[tauri::command(async)]
fn load(
    shared: State<'_, Shared>,
    files: Vec<String>,
    arguments: Vec<String>,
    demo: bool,
) -> Result<String, String> {
    let from: PathBuf = if demo {
        PathBuf::from(EXAMPLES)
    } else {
        PathBuf::new()
    };
    let paths: Vec<PathBuf> = files.iter().map(|name: &String| from.join(name)).collect();
    let (line, folder): (String, PathBuf) = open_command(&paths, &arguments)?;
    shared.ask(line, Some(folder))
}

/// Load the command line's program, if it named one; the answer is "" if not.
#[tauri::command(async)]
fn load_first(shared: State<'_, Shared>) -> Result<String, String> {
    match &shared.first {
        Some((line, folder)) => shared.ask(line.clone(), Some(folder.clone())),
        None => Ok(String::new()),
    }
}

/// The explanation pages, as JSON.
#[tauri::command]
fn pages() -> &'static str {
    PAGES
}

/// The demos, as JSON.
#[tauri::command]
fn demos() -> &'static str {
    DEMOS
}

/// Whether `page` looks like a page id, which is put into a URL and a script.
fn is_page_id(page: &str) -> bool {
    !page.is_empty()
        && page
            .chars()
            .all(|c: char| c.is_ascii_alphanumeric() || ":.-_".contains(c))
}

/// Show a page in the explanation window, or in another one if `fresh`.
#[tauri::command(async)]
fn explain(
    app: AppHandle,
    shared: State<'_, Shared>,
    page: String,
    fresh: bool,
) -> Result<(), String> {
    if !is_page_id(&page) {
        return Err(format!("not a page: {page}"));
    }
    let open: Option<WebviewWindow> = app.get_webview_window(EXPLANATION);
    match open {
        Some(window) if !fresh => {
            window
                .eval(format!("show(\"{page}\")"))
                .map_err(|error: tauri::Error| error.to_string())?;
            window
                .set_focus()
                .map_err(|error: tauri::Error| error.to_string())
        }
        already => {
            let label: String = if already.is_some() {
                let number: u32 = shared.window_number.fetch_add(1, Ordering::Relaxed);
                format!("{EXPLANATION}-{number}")
            } else {
                EXPLANATION.to_string()
            };
            let url: WebviewUrl = WebviewUrl::App(format!("explain.html#{page}").into());
            WebviewWindowBuilder::new(&app, label, url)
                .title("Explanation")
                .inner_size(620.0, 560.0)
                .build()
                .map(|_: WebviewWindow| ())
                .map_err(|error: tauri::Error| error.to_string())
        }
    }
}

/// The command line as files and the program's own arguments, which follow `--`.
fn split_arguments(words: &[String]) -> (Vec<PathBuf>, Vec<String>) {
    let middle: usize = words
        .iter()
        .position(|word: &String| word == "--")
        .unwrap_or(words.len());
    (
        words[..middle].iter().map(PathBuf::from).collect(),
        words.iter().skip(middle + 1).cloned().collect(),
    )
}

/// Start the engine's thread and open the window.
fn main() -> ExitCode {
    let words: Vec<String> = std::env::args().skip(1).collect();
    let (files, arguments): (Vec<PathBuf>, Vec<String>) = split_arguments(&words);
    let first: Option<(String, PathBuf)> = if files.is_empty() {
        None
    } else {
        match open_command(&files, &arguments) {
            Ok(command) => Some(command),
            Err(error) => {
                eprintln!("spimulator-rust-gui: {error}");
                return ExitCode::from(2);
            }
        }
    };
    install_panic_hook();
    let (engine, requests): (Sender<Request>, Receiver<Request>) = channel();
    let (started, ready): (Sender<Started>, Receiver<Started>) = channel();
    std::thread::spawn(move || serve(&requests, &started));
    if let Err(error) = ready
        .recv()
        .unwrap_or_else(|_| Err("the engine did not start".to_string()))
    {
        eprintln!("spimulator-rust-gui: {error}");
        return ExitCode::FAILURE;
    }
    let result: tauri::Result<()> = tauri::Builder::default()
        .manage(Shared {
            engine: Mutex::new(engine),
            first,
            window_number: AtomicU32::new(1),
        })
        .on_window_event(|window: &tauri::Window, event: &tauri::WindowEvent| {
            // Closing the program's window closes the explanations too.
            if window.label() == "main" && matches!(event, tauri::WindowEvent::Destroyed) {
                window.app_handle().exit(0);
            }
        })
        .invoke_handler(tauri::generate_handler![
            session, load, load_first, pages, demos, explain
        ])
        .run(tauri::generate_context!());
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("spimulator-rust-gui: {error}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The arguments after `--` are the program's.
    #[test]
    fn the_command_line_is_split_at_the_dashes() {
        let words: Vec<String> = ["a.asm", "--", "12", "-x"].map(String::from).to_vec();
        let (files, arguments): (Vec<PathBuf>, Vec<String>) = split_arguments(&words);
        assert_eq!(files, [PathBuf::from("a.asm")]);
        assert_eq!(arguments, ["12", "-x"]);
    }

    /// A page id goes into a script, so nothing that could end the string passes.
    #[test]
    fn page_ids_are_plain() {
        assert!(is_page_id("instr:c.eq.s"));
        assert!(!is_page_id("a\"); alert(\""));
        assert!(!is_page_id(""));
    }
}
