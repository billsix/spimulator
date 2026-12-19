//! The `-listing FILE` trace: one line per thing the assembler does
//! (`assembler-event.c` and the listing observer in `spim.c`).
//!
//! `-listing trace.txt` writes a line each time the assembler defines a
//! label, stores an instruction or a datum, or records and later patches a
//! forward reference, each with the source line it came from.
//!
//! # Examples
//!
//! The trace goes to [`Machine::listing`], any `Write`.  Here it is a
//! buffer the example can read back:
//!
//! ```
//! use std::cell::RefCell;
//! use std::io;
//! use std::rc::Rc;
//!
//! use spimulator::machine::Machine;
//!
//! struct Trace(Rc<RefCell<Vec<u8>>>);
//!
//! impl io::Write for Trace {
//!     fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
//!         self.0.borrow_mut().extend_from_slice(bytes);
//!         Ok(bytes.len())
//!     }
//!
//!     fn flush(&mut self) -> io::Result<()> {
//!         Ok(())
//!     }
//! }
//!
//! let trace: Rc<RefCell<Vec<u8>>> = Rc::default();
//! let mut machine: Machine = Machine::new();
//! machine.initialize_world(None, false);
//! machine.listing = Some(Box::new(Trace(Rc::clone(&trace))));
//! let source: &[u8] = b".data\nfirst: .word second\nsecond: .byte 7\n";
//! machine.parser_initialize(source.to_vec(), b"example.s");
//! let errors: i32 = machine.parse_file();
//! assert_eq!(errors, 0);
//! // A forward reference is patched after the statement that defines
//! // its label has been stored.
//! let expected: &str = "\
//! line    2  label  first                    defined at 0x10010000
//! line    2  fref   0x10010000  uses unresolved symbol 'second'
//! line    2  data   0x10010000  word    0x00000000
//! line    3  label  second                   defined at 0x10010004
//! line    3  data   0x10010004  byte    0x07
//! line    3  fres   0x10010000  patched 'second' = 0x10010004
//! ";
//! assert_eq!(String::from_utf8_lossy(&trace.borrow()), expected);
//! ```

use std::io::Write;

use crate::cformat::format_g;
use crate::machine::Machine;

impl Machine {
    /// Write one line of the trace, if a trace was asked for.  A failure
    /// to write is ignored.
    fn listing_write(&mut self, text: &[u8]) {
        if let Some(listing) = self.listing.as_mut() {
            // Like the C engine, ignore a failure to write the trace.
            let _ = listing.write_all(text);
        }
    }

    /// A label was defined at `address`: write its line, if a trace was
    /// asked for.  The name is padded to 24 columns, and a global label is
    /// marked.
    ///
    /// # Examples
    ///
    /// ```
    /// # use std::cell::RefCell;
    /// # use std::io;
    /// # use std::rc::Rc;
    /// # struct Trace(Rc<RefCell<Vec<u8>>>);
    /// # impl io::Write for Trace {
    /// #     fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
    /// #         self.0.borrow_mut().extend_from_slice(bytes);
    /// #         Ok(bytes.len())
    /// #     }
    /// #     fn flush(&mut self) -> io::Result<()> {
    /// #         Ok(())
    /// #     }
    /// # }
    /// use spimulator::machine::Machine;
    ///
    /// // `Trace` is the shared buffer of the module's example.
    /// let trace: Rc<RefCell<Vec<u8>>> = Rc::default();
    /// let mut machine: Machine = Machine::new();
    /// machine.listing = Some(Box::new(Trace(Rc::clone(&trace))));
    /// machine.listing_label_definition(0x0040_0000, "main", true);
    /// machine.listing_label_definition(0x0040_0008, "loop", false);
    /// let expected: &str = "\
    /// line    1  label  main                     defined at 0x00400000  (global)
    /// line    1  label  loop                     defined at 0x00400008
    /// ";
    /// assert_eq!(String::from_utf8_lossy(&trace.borrow()), expected);
    /// ```
    pub fn listing_label_definition(&mut self, address: u32, name: &str, global: bool) {
        if self.listing.is_none() {
            return;
        }
        let line: i32 = self.scanner.line_no();
        let text: String = format!(
            "line {line:4}  label  {name:<24} defined at 0x{address:08x}{}\n",
            if global { "  (global)" } else { "" }
        );
        self.listing_write(text.as_bytes());
    }

    /// An instruction was stored at `address`: write its line, if a trace
    /// was asked for.  The line shows the instruction's listing, which
    /// ends with its own newline, and then `encoding`.
    ///
    /// # Examples
    ///
    /// ```
    /// # use std::cell::RefCell;
    /// # use std::io;
    /// # use std::rc::Rc;
    /// # struct Trace(Rc<RefCell<Vec<u8>>>);
    /// # impl io::Write for Trace {
    /// #     fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
    /// #         self.0.borrow_mut().extend_from_slice(bytes);
    /// #         Ok(bytes.len())
    /// #     }
    /// #     fn flush(&mut self) -> io::Result<()> {
    /// #         Ok(())
    /// #     }
    /// # }
    /// use spimulator::machine::Machine;
    ///
    /// // `Trace` is the shared buffer of the module's example.
    /// let trace: Rc<RefCell<Vec<u8>>> = Rc::default();
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.listing = Some(Box::new(Trace(Rc::clone(&trace))));
    /// // addu $t0, $t1, $t2
    /// machine.memory_write_word(0x0040_0000, 0x012a_4021);
    /// machine.listing_text_instruction(0x0040_0000, 0x012a_4021);
    /// let text: String = String::from_utf8_lossy(&trace.borrow()).into_owned();
    /// let start: &str = "line    1  text   0x00400000  [0x00400000]\t0x012a4021  addu $t0";
    /// assert!(text.starts_with(start));
    /// assert!(text.ends_with("\n  0x012a4021\n"));
    /// ```
    pub fn listing_text_instruction(&mut self, address: u32, encoding: u32) {
        if self.listing.is_none() {
            return;
        }
        let line: i32 = self.scanner.line_no();
        let disassembly: Vec<u8> = self.instruction_to_string(address);
        let mut text: Vec<u8> = format!("line {line:4}  text   0x{address:08x}  ").into_bytes();
        text.extend_from_slice(&disassembly);
        // `%-32s`: pad to 32 bytes.
        text.resize(text.len() + 32usize.saturating_sub(disassembly.len()), b' ');
        text.extend_from_slice(format!("  0x{encoding:08x}\n").as_bytes());
        self.listing_write(&text);
    }

    /// A `.byte` value was stored: write its line, if a trace was asked
    /// for.  Only the low byte of `value` is shown.
    ///
    /// # Examples
    ///
    /// ```
    /// # use std::cell::RefCell;
    /// # use std::io;
    /// # use std::rc::Rc;
    /// # struct Trace(Rc<RefCell<Vec<u8>>>);
    /// # impl io::Write for Trace {
    /// #     fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
    /// #         self.0.borrow_mut().extend_from_slice(bytes);
    /// #         Ok(bytes.len())
    /// #     }
    /// #     fn flush(&mut self) -> io::Result<()> {
    /// #         Ok(())
    /// #     }
    /// # }
    /// use spimulator::machine::Machine;
    ///
    /// // `Trace` is the shared buffer of the module's example.
    /// let trace: Rc<RefCell<Vec<u8>>> = Rc::default();
    /// let mut machine: Machine = Machine::new();
    /// machine.listing = Some(Box::new(Trace(Rc::clone(&trace))));
    /// machine.listing_data_byte(0x1001_0000, 0x141);
    /// let expected: &[u8] = b"line    1  data   0x10010000  byte    0x41\n";
    /// assert_eq!(trace.borrow().as_slice(), expected);
    /// ```
    pub fn listing_data_byte(&mut self, address: u32, value: i32) {
        if self.listing.is_some() {
            let line: i32 = self.scanner.line_no();
            let text: String = format!(
                "line {line:4}  data   0x{address:08x}  byte    0x{:02x}\n",
                value & 0xff
            );
            self.listing_write(text.as_bytes());
        }
    }

    /// A `.half` value was stored: write its line, if a trace was asked
    /// for.  Only the low half of `value` is shown.
    ///
    /// # Examples
    ///
    /// ```
    /// # use std::cell::RefCell;
    /// # use std::io;
    /// # use std::rc::Rc;
    /// # struct Trace(Rc<RefCell<Vec<u8>>>);
    /// # impl io::Write for Trace {
    /// #     fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
    /// #         self.0.borrow_mut().extend_from_slice(bytes);
    /// #         Ok(bytes.len())
    /// #     }
    /// #     fn flush(&mut self) -> io::Result<()> {
    /// #         Ok(())
    /// #     }
    /// # }
    /// use spimulator::machine::Machine;
    ///
    /// // `Trace` is the shared buffer of the module's example.
    /// let trace: Rc<RefCell<Vec<u8>>> = Rc::default();
    /// let mut machine: Machine = Machine::new();
    /// machine.listing = Some(Box::new(Trace(Rc::clone(&trace))));
    /// machine.listing_data_half(0x1001_0002, -2);
    /// let expected: &[u8] = b"line    1  data   0x10010002  half    0xfffe\n";
    /// assert_eq!(trace.borrow().as_slice(), expected);
    /// ```
    pub fn listing_data_half(&mut self, address: u32, value: i32) {
        if self.listing.is_some() {
            let line: i32 = self.scanner.line_no();
            let text: String = format!(
                "line {line:4}  data   0x{address:08x}  half    0x{:04x}\n",
                value & 0xffff
            );
            self.listing_write(text.as_bytes());
        }
    }

    /// A `.word` value was stored: write its line, if a trace was asked
    /// for.
    ///
    /// # Examples
    ///
    /// ```
    /// # use std::cell::RefCell;
    /// # use std::io;
    /// # use std::rc::Rc;
    /// # struct Trace(Rc<RefCell<Vec<u8>>>);
    /// # impl io::Write for Trace {
    /// #     fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
    /// #         self.0.borrow_mut().extend_from_slice(bytes);
    /// #         Ok(bytes.len())
    /// #     }
    /// #     fn flush(&mut self) -> io::Result<()> {
    /// #         Ok(())
    /// #     }
    /// # }
    /// use spimulator::machine::Machine;
    ///
    /// // `Trace` is the shared buffer of the module's example.
    /// let trace: Rc<RefCell<Vec<u8>>> = Rc::default();
    /// let mut machine: Machine = Machine::new();
    /// machine.listing = Some(Box::new(Trace(Rc::clone(&trace))));
    /// machine.listing_data_word(0x1001_0004, -1);
    /// let expected: &[u8] = b"line    1  data   0x10010004  word    0xffffffff\n";
    /// assert_eq!(trace.borrow().as_slice(), expected);
    /// ```
    pub fn listing_data_word(&mut self, address: u32, value: i32) {
        if self.listing.is_some() {
            let line: i32 = self.scanner.line_no();
            let text: String = format!(
                "line {line:4}  data   0x{address:08x}  word    0x{:08x}\n",
                value as u32
            );
            self.listing_write(text.as_bytes());
        }
    }

    /// A `.double` value was stored: write its line, if a trace was asked
    /// for.  The value is printed as C's `%.18g` prints it.
    ///
    /// # Examples
    ///
    /// ```
    /// # use std::cell::RefCell;
    /// # use std::io;
    /// # use std::rc::Rc;
    /// # struct Trace(Rc<RefCell<Vec<u8>>>);
    /// # impl io::Write for Trace {
    /// #     fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
    /// #         self.0.borrow_mut().extend_from_slice(bytes);
    /// #         Ok(bytes.len())
    /// #     }
    /// #     fn flush(&mut self) -> io::Result<()> {
    /// #         Ok(())
    /// #     }
    /// # }
    /// use spimulator::machine::Machine;
    ///
    /// // `Trace` is the shared buffer of the module's example.
    /// let trace: Rc<RefCell<Vec<u8>>> = Rc::default();
    /// let mut machine: Machine = Machine::new();
    /// machine.listing = Some(Box::new(Trace(Rc::clone(&trace))));
    /// machine.listing_data_double(0x1001_0008, 1.5);
    /// let expected: &[u8] = b"line    1  data   0x10010008  double  1.5\n";
    /// assert_eq!(trace.borrow().as_slice(), expected);
    /// ```
    pub fn listing_data_double(&mut self, address: u32, value: f64) {
        if self.listing.is_some() {
            let line: i32 = self.scanner.line_no();
            let text: String = format!(
                "line {line:4}  data   0x{address:08x}  double  {}\n",
                format_g(false, 18, value)
            );
            self.listing_write(text.as_bytes());
        }
    }

    /// A string of `length` bytes was stored: write its line, if a trace
    /// was asked for.  `null_terminate` says a NUL followed it (`.asciiz`).
    ///
    /// # Examples
    ///
    /// ```
    /// # use std::cell::RefCell;
    /// # use std::io;
    /// # use std::rc::Rc;
    /// # struct Trace(Rc<RefCell<Vec<u8>>>);
    /// # impl io::Write for Trace {
    /// #     fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
    /// #         self.0.borrow_mut().extend_from_slice(bytes);
    /// #         Ok(bytes.len())
    /// #     }
    /// #     fn flush(&mut self) -> io::Result<()> {
    /// #         Ok(())
    /// #     }
    /// # }
    /// use spimulator::machine::Machine;
    ///
    /// // `Trace` is the shared buffer of the module's example.
    /// let trace: Rc<RefCell<Vec<u8>>> = Rc::default();
    /// let mut machine: Machine = Machine::new();
    /// machine.listing = Some(Box::new(Trace(Rc::clone(&trace))));
    /// machine.listing_data_string(0x1001_0010, 5, true);
    /// machine.listing_data_string(0x1001_0016, 2, false);
    /// let expected: &str = "\
    /// line    1  data   0x10010010  string  len=5 (+\\0)
    /// line    1  data   0x10010016  string  len=2
    /// ";
    /// assert_eq!(String::from_utf8_lossy(&trace.borrow()), expected);
    /// ```
    pub fn listing_data_string(&mut self, address: u32, length: usize, null_terminate: bool) {
        if self.listing.is_some() {
            let line: i32 = self.scanner.line_no();
            let text: String = format!(
                "line {line:4}  data   0x{address:08x}  string  len={length}{}\n",
                if null_terminate { " (+\\0)" } else { "" }
            );
            self.listing_write(text.as_bytes());
        }
    }

    /// The datum or instruction at `from` uses the undefined `symbol`:
    /// write the line of the forward reference, if a trace was asked for.
    ///
    /// # Examples
    ///
    /// ```
    /// # use std::cell::RefCell;
    /// # use std::io;
    /// # use std::rc::Rc;
    /// # struct Trace(Rc<RefCell<Vec<u8>>>);
    /// # impl io::Write for Trace {
    /// #     fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
    /// #         self.0.borrow_mut().extend_from_slice(bytes);
    /// #         Ok(bytes.len())
    /// #     }
    /// #     fn flush(&mut self) -> io::Result<()> {
    /// #         Ok(())
    /// #     }
    /// # }
    /// use spimulator::machine::Machine;
    ///
    /// // `Trace` is the shared buffer of the module's example.
    /// let trace: Rc<RefCell<Vec<u8>>> = Rc::default();
    /// let mut machine: Machine = Machine::new();
    /// machine.listing = Some(Box::new(Trace(Rc::clone(&trace))));
    /// machine.listing_forward_ref(0x0040_0000, "done");
    /// let expected: &[u8] = b"line    1  fref   0x00400000  uses unresolved symbol 'done'\n";
    /// assert_eq!(trace.borrow().as_slice(), expected);
    /// ```
    pub fn listing_forward_ref(&mut self, from: u32, symbol: &str) {
        if self.listing.is_some() {
            let line: i32 = self.scanner.line_no();
            let text: String =
                format!("line {line:4}  fref   0x{from:08x}  uses unresolved symbol '{symbol}'\n");
            self.listing_write(text.as_bytes());
        }
    }

    /// The forward reference at `at` was patched with `value`, the
    /// address of `symbol`: write its line, if a trace was asked for.
    ///
    /// # Examples
    ///
    /// ```
    /// # use std::cell::RefCell;
    /// # use std::io;
    /// # use std::rc::Rc;
    /// # struct Trace(Rc<RefCell<Vec<u8>>>);
    /// # impl io::Write for Trace {
    /// #     fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
    /// #         self.0.borrow_mut().extend_from_slice(bytes);
    /// #         Ok(bytes.len())
    /// #     }
    /// #     fn flush(&mut self) -> io::Result<()> {
    /// #         Ok(())
    /// #     }
    /// # }
    /// use spimulator::machine::Machine;
    ///
    /// // `Trace` is the shared buffer of the module's example.
    /// let trace: Rc<RefCell<Vec<u8>>> = Rc::default();
    /// let mut machine: Machine = Machine::new();
    /// machine.listing = Some(Box::new(Trace(Rc::clone(&trace))));
    /// machine.listing_forward_resolved(0x0040_0000, "done", 0x0040_0004);
    /// let expected: &[u8] = b"line    1  fres   0x00400000  patched 'done' = 0x00400004\n";
    /// assert_eq!(trace.borrow().as_slice(), expected);
    /// ```
    pub fn listing_forward_resolved(&mut self, at: u32, symbol: &str, value: i32) {
        if self.listing.is_some() {
            let line: i32 = self.scanner.line_no();
            let text: String = format!(
                "line {line:4}  fres   0x{at:08x}  patched '{symbol}' = 0x{:08x}\n",
                value as u32
            );
            self.listing_write(text.as_bytes());
        }
    }
}
