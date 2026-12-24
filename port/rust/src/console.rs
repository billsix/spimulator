//! The console: the program's input and output, read and written the way
//! the C engine does (the IO functions of `spim.c`).
//!
//! The C engine reads its input straight from file descriptor 0 with
//! `read(2)`, one byte at a time, never through a buffer.  That matters:
//! the REPL's commands, the program's `read_int`, and a program's own
//! `read` syscall on descriptor 0 all take turns on the same input, and
//! none may swallow bytes meant for another.  Rust's `std::io::stdin` is
//! buffered, so the port calls the C library's `read`, `write`, `open`,
//! `close` and `poll` directly; Rust's standard library is linked with the
//! C library anyway, so this needs no extra crate.
//!
//! # Examples
//!
//! The descriptor functions answer as the C library does: a count or a
//! descriptor, or -1 on an error.  (`/dev/null` is empty to read and
//! accepts everything written; flag 1 is `O_WRONLY`.)
//!
//! ```
//! use spimulator::console::{close_fd, open_path, write_fd};
//!
//! let fd: i32 = open_path(b"/dev/null", 1, 0);
//! assert!(fd >= 0);
//! assert_eq!(write_fd(fd, b"discarded"), 9);
//! assert_eq!(close_fd(fd), 0);
//! assert_eq!(close_fd(fd), -1); // already closed
//! ```

use std::ffi::{c_char, c_int, c_short, c_ulong, c_void, CString};
use std::os::fd::{FromRawFd, OwnedFd};

use crate::machine::{error, write_stdout, RunErrorUnwind};

/// The C library functions the console needs (POSIX).
mod sys {
    use std::ffi::{c_char, c_int, c_short, c_ulong, c_void};

    /// One descriptor to watch, for `poll`.
    #[repr(C)]
    pub struct PollFd {
        /// The descriptor.
        pub fd: c_int,
        /// The events to look for.
        pub events: c_short,
        /// The events found, filled in by `poll`.
        pub revents: c_short,
    }

    extern "C" {
        /// `read(2)`: read up to `count` bytes into `buffer`.
        pub fn read(fd: c_int, buffer: *mut c_void, count: usize) -> isize;
        /// `write(2)`: write `count` bytes of `buffer`.
        pub fn write(fd: c_int, buffer: *const c_void, count: usize) -> isize;
        /// `open(2)`: open the file at `path`; the mode is the variadic
        /// third argument.
        pub fn open(path: *const c_char, flags: c_int, ...) -> c_int;
        /// `close(2)`: close a descriptor.
        pub fn close(fd: c_int) -> c_int;
        /// `fcntl(2)`, with an int as its argument.
        pub fn fcntl(fd: c_int, command: c_int, ...) -> c_int;
        /// `dup2(2)`: make `to` a descriptor for the file `from` is open on.
        pub fn dup2(from: c_int, to: c_int) -> c_int;
        /// `pipe(2)`: the two ends of a new pipe, the reader first.
        pub fn pipe(fds: *mut c_int) -> c_int;
        /// `ioctl(2)`, with a pointer to an int as its argument.
        pub fn ioctl(fd: c_int, request: c_ulong, ...) -> c_int;
        /// `poll(2)`: wait up to `timeout` milliseconds for an event on
        /// one of `nfds` descriptors.
        pub fn poll(fds: *mut PollFd, nfds: u64, timeout: c_int) -> c_int;
        /// `signal(2)`: set a signal's disposition; returns the old one.
        pub fn signal(signum: c_int, handler: usize) -> usize;
    }
}

/// `ioctl`'s "how many bytes are there to read".
const FIONREAD: c_ulong = 0x541b;

/// A new descriptor for the file `fd` is open on, numbered 100 or more.
///
/// The session's own descriptors go there, so that the first file the program
/// opens is 3, as it is under the command-line simulator.
///
/// # Panics
///
/// When the process has no descriptor left.
///
/// # Examples
///
/// ```
/// use std::os::fd::{AsRawFd, OwnedFd};
///
/// let copy: OwnedFd = spimulator::console::duplicate(2);
/// assert!(copy.as_raw_fd() >= 100);
/// ```
pub fn duplicate(fd: i32) -> OwnedFd {
    // SAFETY: F_DUPFD takes an int, no pointer; the descriptor it returns is
    // new, so nothing else owns it.
    unsafe {
        let copy: c_int = sys::fcntl(fd as c_int, F_DUPFD, 100 as c_int);
        assert!(copy >= 0, "fcntl({fd}, F_DUPFD) failed");
        OwnedFd::from_raw_fd(copy)
    }
}

/// Make `to` a descriptor for the file `from` is open on.
///
/// Its callers are in [`crate::session`]: redirecting a standard descriptor
/// in an example would take the test runner's.
pub fn duplicate_onto(from: i32, to: i32) {
    // SAFETY: dup2 takes no pointers.
    unsafe {
        sys::dup2(from as c_int, to as c_int);
    }
}

/// The two ends of a new pipe, the reader first.
///
/// # Panics
///
/// When the process has no descriptor left.
///
/// # Examples
///
/// ```
/// use spimulator::console::{close_fd, open_pipe, unread_bytes, write_fd};
///
/// let [reader, writer]: [i32; 2] = open_pipe();
/// assert_eq!(write_fd(writer, b"abc"), 3);
/// assert_eq!(unread_bytes(reader), 3);
/// assert_eq!((close_fd(reader), close_fd(writer)), (0, 0));
/// ```
pub fn open_pipe() -> [i32; 2] {
    let mut ends: [c_int; 2] = [0; 2];
    // SAFETY: ends is an array of the two ints pipe fills in.
    let status: c_int = unsafe { sys::pipe(ends.as_mut_ptr()) };
    assert!(status == 0, "pipe() failed");
    ends
}

/// How many bytes can be read from `fd` now.  The example of [`open_pipe`]
/// shows it.
pub fn unread_bytes(fd: i32) -> usize {
    let mut count: c_int = 0;
    // SAFETY: FIONREAD writes one int through the pointer.
    unsafe {
        sys::ioctl(fd as c_int, FIONREAD, &raw mut count);
    }
    usize::try_from(count).unwrap_or(0)
}

/// `fcntl`'s "duplicate, numbered at least the argument" command.
const F_DUPFD: c_int = 0;

/// `poll`'s "data to read" event.
const POLLIN: c_short = 1;

/// `read(fd, buffer)`: the bytes read, 0 at end of input, -1 on error.
///
/// # Examples
///
/// `/dev/null` is at its end from the start (flag 0 is `O_RDONLY`), and
/// -1 is no descriptor:
///
/// ```
/// use spimulator::console::{close_fd, open_path, read_fd};
///
/// let mut buffer: [u8; 4] = [0; 4];
/// let fd: i32 = open_path(b"/dev/null", 0, 0);
/// assert_eq!(read_fd(fd, &mut buffer), 0);
/// assert_eq!(close_fd(fd), 0);
/// assert_eq!(read_fd(-1, &mut buffer), -1);
/// ```
pub fn read_fd(fd: i32, buffer: &mut [u8]) -> isize {
    // SAFETY: the pointer and length describe `buffer`, which is valid for
    // writes of `buffer.len()` bytes for the duration of the call.
    unsafe {
        sys::read(
            fd as c_int,
            buffer.as_mut_ptr().cast::<c_void>(),
            buffer.len(),
        )
    }
}

/// `write(fd, buffer)`: the bytes written, or -1.
///
/// # Examples
///
/// ```
/// use spimulator::console::{close_fd, open_path, write_fd};
///
/// let fd: i32 = open_path(b"/dev/null", 1, 0); // O_WRONLY
/// assert_eq!(write_fd(fd, b"hello"), 5);
/// assert_eq!(close_fd(fd), 0);
/// assert_eq!(write_fd(-1, b"hello"), -1);
/// ```
pub fn write_fd(fd: i32, buffer: &[u8]) -> isize {
    // SAFETY: the pointer and length describe `buffer`, valid for reads.
    unsafe { sys::write(fd as c_int, buffer.as_ptr().cast::<c_void>(), buffer.len()) }
}

/// `open(path, flags, mode)`: a descriptor, or -1.  The flags and mode are
/// the host's values, passed through unchanged as in the C engine.
///
/// A path with a NUL byte in it cannot be a C string, and gives -1.
///
/// # Examples
///
/// ```
/// use spimulator::console::{close_fd, open_path};
///
/// let fd: i32 = open_path(b"/dev/null", 0, 0); // O_RDONLY
/// assert!(fd >= 0);
/// assert_eq!(close_fd(fd), 0);
/// assert_eq!(open_path(b"/no/such/directory/file", 0, 0), -1);
/// assert_eq!(open_path(b"bad\0name", 0, 0), -1);
/// ```
pub fn open_path(path: &[u8], flags: i32, mode: i32) -> i32 {
    let Ok(path) = CString::new(path.to_vec()) else {
        return -1;
    };
    // SAFETY: `path` is a NUL-terminated string that outlives the call;
    // `open` reads its third (variadic) argument as an int mode.
    unsafe {
        sys::open(
            path.as_ptr().cast::<c_char>(),
            flags as c_int,
            mode as c_int,
        )
    }
}

/// Let a write to a closed pipe end the process, as it ends a C program.
///
/// A Rust program starts with `SIGPIPE` ignored, so a write to a closed
/// pipe fails instead; the engine ignores write failures as the C engine
/// does, and `spimulator-rust -f yes.asm | head -3` would never stop.
///
/// It changes how the whole process treats a signal, so it has no
/// example.
pub fn restore_sigpipe() {
    const SIGPIPE: c_int = 13;
    const SIG_DFL: usize = 0;
    // SAFETY: setting a signal's disposition back to the default is
    // always valid; no handler code runs in this process.
    unsafe {
        sys::signal(SIGPIPE, SIG_DFL);
    }
}

/// `close(fd)`: 0, or -1.
///
/// # Examples
///
/// ```
/// use spimulator::console::{close_fd, open_path};
///
/// let fd: i32 = open_path(b"/dev/null", 0, 0);
/// assert_eq!(close_fd(fd), 0);
/// assert_eq!(close_fd(-1), -1);
/// ```
pub fn close_fd(fd: i32) -> i32 {
    // SAFETY: closing any integer is defined: an invalid one fails.
    unsafe { sys::close(fd as c_int) }
}

/// Read one byte of input, or `None` at its end.
///
/// It reads descriptor 0, the process's input, so it has no example.
pub fn read_input_byte() -> Option<u8> {
    let mut byte: [u8; 1] = [0];
    if read_fd(0, &mut byte) <= 0 {
        None
    } else {
        Some(byte[0])
    }
}

/// Read like `fgets`: up to `size - 1` bytes, stopping after a newline,
/// then a NUL if there is room (`read_input`).  Returns the number of
/// bytes read; 0 means end of input.
///
/// A byte that does not fit in `buffer` is read and dropped, so `size`
/// may be larger than the buffer.
///
/// # Examples
///
/// With a `size` of 1 there is room only for the NUL, so nothing is
/// read from the input (the other sizes read descriptor 0, which an
/// example cannot supply):
///
/// ```
/// use spimulator::console::read_input;
///
/// let mut buffer: [u8; 2] = [b'x', b'y'];
/// assert_eq!(read_input(&mut buffer, 1), 0);
/// assert_eq!(buffer, [0, b'y']);
/// ```
pub fn read_input(buffer: &mut [u8], size: i32) -> usize {
    let mut room: i32 = size;
    let mut count: usize = 0;
    while room > 1 {
        let Some(byte) = read_input_byte() else {
            break;
        };
        if let Some(slot) = buffer.get_mut(count) {
            *slot = byte;
        }
        room -= 1;
        count += 1;
        if byte == b'\n' {
            break;
        }
    }
    if room > 0 {
        if let Some(slot) = buffer.get_mut(count) {
            *slot = 0;
        }
    }
    count
}

/// Read an integer like `scanf("%ld")` (`read_integer_input`): skip white
/// space, an optional sign, digits.  Only the number and the byte after it
/// are taken from the input.  Returns `None` at end of input or if no
/// digit came.
///
/// It reads descriptor 0, so it has no example.  For the input
/// `"  -42\nrest"` it returns `Some(-42)` and leaves `"rest"` unread.
pub fn read_integer_input() -> Option<i64> {
    let mut next: Option<u8> = read_input_byte();
    while matches!(next, Some(b' ' | b'\t' | b'\n' | b'\r')) {
        next = read_input_byte();
    }
    let mut sign: i64 = 1;
    if let Some(c @ (b'-' | b'+')) = next {
        if c == b'-' {
            sign = -1;
        }
        next = read_input_byte();
    }
    let mut value: i64 = 0;
    let mut got_digit: bool = false;
    while let Some(c @ b'0'..=b'9') = next {
        got_digit = true;
        value = value.wrapping_mul(10).wrapping_add(i64::from(c - b'0'));
        next = read_input_byte();
    }
    got_digit.then(|| sign.wrapping_mul(value))
}

/// True if a character can be read now without waiting (only with
/// `-mapped_io`; `console_input_available`).
///
/// # Examples
///
/// Without mapped IO the input is never looked at:
///
/// ```
/// use spimulator::console::console_input_available;
///
/// assert!(!console_input_available(false));
/// ```
pub fn console_input_available(mapped_io: bool) -> bool {
    if !mapped_io {
        return false;
    }
    let mut descriptor: sys::PollFd = sys::PollFd {
        fd: 0,
        events: POLLIN,
        revents: 0,
    };
    // SAFETY: `descriptor` is one valid `pollfd` for the call; a zero
    // timeout means `poll` only looks.
    let ready: c_int = unsafe { sys::poll(&mut descriptor, 1, 0) };
    ready > 0
}

/// Read one typed character for the memory-mapped receiver
/// (`get_console_char`).  Control-C interrupts the program.
///
/// At the end of input it returns 0.  It reads descriptor 0, so it has
/// no example.
///
/// # Panics
///
/// On Control-C (byte 3) it prints "Execution interrupted" on stderr and
/// unwinds to the top level, as [`crate::machine::run_error`] does.
pub fn get_console_char() -> u8 {
    let byte: u8 = read_input_byte().unwrap_or(0);
    if byte == 3 {
        error("\nExecution interrupted\n");
        std::panic::panic_any(RunErrorUnwind);
    }
    byte
}

/// Print one character for the memory-mapped transmitter.
///
/// It writes to stdout, so it has no example.
pub fn put_console_char(c: u8) {
    write_stdout(&[c]);
}

/// Read a REPL command line from input, without its newline, the way the
/// C engine's line editor does when the input is not a terminal; `None` at
/// end of input.
///
/// A last line with no newline is still returned.  It reads descriptor
/// 0, so it has no example.
pub fn read_command_line() -> Option<Vec<u8>> {
    let mut line: Vec<u8> = Vec::new();
    loop {
        match read_input_byte() {
            None => return if line.is_empty() { None } else { Some(line) },
            Some(b'\n') => return Some(line),
            Some(byte) => line.push(byte),
        }
    }
}
