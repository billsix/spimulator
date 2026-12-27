//! The symbol table: labels, their addresses, and the forward references
//! waiting for them (`symbol-table.c`).
//!
//! When the assembler meets `beq $t0, $t1, done` before `done:` is
//! defined, it cannot fill in the branch offset yet.  It records a *use*
//! of `done` and finishes the instruction later, when the label is
//! defined.  Data can wait the same way (`.word done`).
//!
//! The C engine keeps labels in a hash table of 8191 chains.  The order of
//! the chains is visible: `print_symbols` and the "undefined symbols"
//! message list labels in table order.  So the port keeps the same hash
//! function and the same chains, newest label first in each chain.
//!
//! # Examples
//!
//! A `.word` that names a label defined further down is patched when the
//! label is defined:
//!
//! ```
//! use spimulator::machine::Machine;
//!
//! let mut machine: Machine = Machine::new();
//! machine.initialize_world(None, false);
//! let source: &[u8] = b".data\nfirst: .word second\nsecond: .word 7\n";
//! machine.parser_initialize(source.to_vec(), b"example.s");
//! let errors: i32 = machine.parse_file();
//! assert_eq!(errors, 0);
//! let first: u32 = machine.find_symbol_address("first");
//! let second: u32 = machine.find_symbol_address("second");
//! assert_eq!(second, first + 4);
//! assert_eq!(machine.memory_read_word(first) as u32, second);
//! ```

use crate::instruction::{InstRef, Instruction};
use crate::machine::Machine;
use crate::memory::DATA_BOTTOM;

/// An index into [`SymbolTable::labels`].  Labels are never freed while a
/// program is loaded (instructions keep referring to them), so an index
/// stays valid until the machine is reinitialized.
pub type LabelId = usize;

/// The number of hash chains (`LABEL_HASH_TABLE_SIZE`).
const HASH_TABLE_SIZE: usize = 8191;

/// What a forward reference is waiting to patch.
///
/// # Examples
///
/// ```
/// use spimulator::symbol_table::UseSite;
/// // `.half label+2`: two bytes that will hold the label's address plus 2.
/// let site: UseSite = UseSite::Data {
///     offset: 2,
///     width: 2,
/// };
/// assert!(matches!(site, UseSite::Data { width: 2, .. }));
/// ```
#[derive(Clone, Debug)]
pub enum UseSite {
    /// The `width` bytes of data at the use's address hold the label's
    /// address plus `offset` (`.word label+4`).
    Data {
        /// The constant added to the label's address.
        offset: i32,
        /// How many bytes were stored: 1, 2 or 4.
        width: i32,
    },
    /// An instruction whose immediate or target field needs the label.
    /// It is shared with the text segment, so patching it here patches
    /// the instruction in memory.
    Instruction(InstRef),
}

/// One forward reference (`label_use`).
#[derive(Clone, Debug)]
pub struct LabelUse {
    /// What to patch.
    pub site: UseSite,
    /// The address of the instruction or datum.
    pub address: u32,
}

/// A label (`struct label`).
///
/// # Examples
///
/// ```
/// use spimulator::symbol_table::Label;
/// let label: Label = Label {
///     name: String::from("main"),
///     address: 0x0040_0024,
///     global: true,
///     ..Label::default()
/// };
/// assert!(label.is_defined());
/// assert!(label.uses.is_empty());
/// ```
#[derive(Clone, Debug, Default)]
pub struct Label {
    /// The label's name.
    pub name: String,
    /// Its address, or 0 while it is undefined.  For a constant
    /// (`X = 5`), its value, which may be 0.
    pub address: i64,
    /// Declared with `.globl`: visible to the files loaded after this one.
    pub global: bool,
    /// Placed in the small data area addressed off `$gp` (`.extern`).
    pub gp: bool,
    /// A constant (`X = 5`), not an address.
    pub constant: bool,
    /// Forward references waiting for the label, most recent last.
    pub uses: Vec<LabelUse>,
}

impl Label {
    /// True once the symbol has its value (`SYMBOL_IS_DEFINED`).  A label
    /// is defined once it has an address, and no address is 0.  A constant
    /// is defined whatever its value: `ZERO = 0` defines `ZERO`.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::symbol_table::Label;
    /// let mut label: Label = Label::default();
    /// assert!(!label.is_defined());
    /// label.address = 0x1001_0000;
    /// assert!(label.is_defined());
    /// let zero: Label = Label {
    ///     constant: true,
    ///     ..Label::default()
    /// };
    /// assert!(zero.is_defined());
    /// ```
    pub fn is_defined(&self) -> bool {
        self.address != 0 || self.constant
    }
}

/// The table of labels.
///
/// # Examples
///
/// ```
/// use spimulator::symbol_table::{LabelId, SymbolTable};
/// let mut symbols: SymbolTable = SymbolTable::default();
/// let main: LabelId = symbols.lookup("main");
/// symbols.label_mut(main).address = 0x0040_0000;
/// assert_eq!(symbols.find("main"), Some(main));
/// assert_eq!(symbols.label(main).address, 0x0040_0000);
/// assert_eq!(symbols.find("other"), None);
/// ```
#[derive(Clone, Debug)]
pub struct SymbolTable {
    /// Every label created since the table was last cleared.
    pub labels: Vec<Label>,
    /// The hash chains; each chain lists its labels newest first.
    chains: Vec<Vec<LabelId>>,
    /// The labels of the file being assembled that are not global, newest
    /// first (`local_labels`); they are removed when the file ends.
    local_labels: Vec<LabelId>,
}

impl Default for SymbolTable {
    /// An empty table: no label, and every hash chain empty.
    fn default() -> Self {
        SymbolTable {
            labels: Vec::new(),
            chains: vec![Vec::new(); HASH_TABLE_SIZE],
            local_labels: Vec::new(),
        }
    }
}

/// The C engine's hash of a label name (`get_hash`).
///
/// It starts from the length and folds in each character, multiplying by
/// 613, keeps 30 bits, and takes the remainder by the table size.  A
/// character is first sign-extended, as C's `(unsigned)(char)` does.
///
/// # Examples
///
/// ```
/// use spimulator::symbol_table::hash_name;
/// assert_eq!(hash_name("a"), 710); // 1 * 613 + 97
/// assert_eq!(hash_name("main"), 6536);
/// ```
pub fn hash_name(name: &str) -> usize {
    let bytes: &[u8] = name.as_bytes();
    let mut hash: u32 = bytes.len() as u32;
    for byte in bytes {
        let sign_extended: u32 = i32::from(*byte as i8) as u32;
        hash = hash.wrapping_mul(613).wrapping_add(sign_extended);
    }
    hash &= (1 << 30) - 1;
    (hash % HASH_TABLE_SIZE as u32) as usize
}

impl SymbolTable {
    /// Forget every label (`initialize_symbol_table`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::symbol_table::SymbolTable;
    /// let mut symbols: SymbolTable = SymbolTable::default();
    /// symbols.lookup("main");
    /// symbols.clear();
    /// assert_eq!(symbols.find("main"), None);
    /// assert!(symbols.labels.is_empty());
    /// ```
    pub fn clear(&mut self) {
        *self = SymbolTable::default();
    }

    /// The label named `name`, if the table has one (`label_is_defined`,
    /// which, despite its name, does not check that it is defined).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::symbol_table::{LabelId, SymbolTable};
    /// let mut symbols: SymbolTable = SymbolTable::default();
    /// assert_eq!(symbols.find("loop"), None);
    /// let id: LabelId = symbols.lookup("loop");
    /// assert_eq!(symbols.find("loop"), Some(id));
    /// assert!(!symbols.label(id).is_defined());
    /// ```
    pub fn find(&self, name: &str) -> Option<LabelId> {
        self.chains[hash_name(name)]
            .iter()
            .copied()
            .find(|id: &LabelId| self.labels[*id].name == name)
    }

    /// The label named `name`, created undefined if it is new
    /// (`lookup_label`).  A new label goes at the head of its chain.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::symbol_table::{LabelId, SymbolTable};
    /// let mut symbols: SymbolTable = SymbolTable::default();
    /// let first: LabelId = symbols.lookup("loop");
    /// let other: LabelId = symbols.lookup("done");
    /// assert_ne!(first, other);
    /// // Asking again finds the same label; it is not created twice.
    /// assert_eq!(symbols.lookup("loop"), first);
    /// assert_eq!(symbols.labels.len(), 2);
    /// ```
    pub fn lookup(&mut self, name: &str) -> LabelId {
        if let Some(id) = self.find(name) {
            return id;
        }
        let id: LabelId = self.labels.len();
        self.labels.push(Label {
            name: name.to_string(),
            ..Label::default()
        });
        self.chains[hash_name(name)].insert(0, id);
        id
    }

    /// The label with index `id`.
    ///
    /// # Panics
    ///
    /// Panics if `id` is not an index this table gave out since it was
    /// last cleared.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::symbol_table::{LabelId, SymbolTable};
    /// let mut symbols: SymbolTable = SymbolTable::default();
    /// let id: LabelId = symbols.lookup("buffer");
    /// assert_eq!(symbols.label(id).name, "buffer");
    /// assert_eq!(symbols.label(id).address, 0);
    /// ```
    pub fn label(&self, id: LabelId) -> &Label {
        &self.labels[id]
    }

    /// The label with index `id`, to change.
    ///
    /// # Panics
    ///
    /// Panics if `id` is not an index this table gave out since it was
    /// last cleared.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::symbol_table::{LabelId, SymbolTable};
    /// let mut symbols: SymbolTable = SymbolTable::default();
    /// let id: LabelId = symbols.lookup("main");
    /// symbols.label_mut(id).global = true;
    /// assert!(symbols.label(id).global);
    /// ```
    pub fn label_mut(&mut self, id: LabelId) -> &mut Label {
        &mut self.labels[id]
    }

    /// Every label in table order: chain by chain, newest first in each.
    ///
    /// # Examples
    ///
    /// The order is the hash's, not the order of creation:
    ///
    /// ```
    /// use spimulator::symbol_table::{hash_name, LabelId, SymbolTable};
    /// let mut symbols: SymbolTable = SymbolTable::default();
    /// let main: LabelId = symbols.lookup("main");
    /// let a: LabelId = symbols.lookup("a");
    /// assert!(hash_name("a") < hash_name("main"));
    /// assert_eq!(symbols.in_table_order(), [a, main]);
    /// ```
    pub fn in_table_order(&self) -> Vec<LabelId> {
        self.chains.iter().flatten().copied().collect()
    }
}

impl Machine {
    /// Define label `name` at `address` (`record_label`).  If
    /// `resolve_uses`, patch the forward references waiting for it now.
    /// Defining a label a second time is a parse error, printed on stderr,
    /// and the first address stays.  A label that is not global joins the
    /// file's local labels.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::symbol_table::LabelId;
    /// let mut machine: Machine = Machine::new();
    /// let id: LabelId = machine.record_label("loop", 0x0040_0008, false);
    /// assert_eq!(machine.symbols.label(id).address, 0x0040_0008);
    /// assert_eq!(machine.find_symbol_address("loop"), 0x0040_0008);
    /// ```
    pub fn record_label(&mut self, name: &str, address: u32, resolve_uses: bool) -> LabelId {
        let id: LabelId = self.symbols.lookup(name);
        if !self.symbols.label(id).gp {
            if self.symbols.label(id).is_defined() {
                self.parse_error("Label is defined for the second time");
                return id;
            }
            self.symbols.label_mut(id).address = i64::from(address);
        }
        self.finish_definition(id, address, resolve_uses)
    }

    /// Define `name` as a constant with `value` (`NAME = VALUE`,
    /// `record_constant`) and patch the references waiting for it.  The
    /// value may be 0.  Defining a name a second time is a parse error,
    /// printed on stderr, and the first value stays.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::symbol_table::LabelId;
    /// let mut machine: Machine = Machine::new();
    /// let id: LabelId = machine.record_constant("ZERO", 0);
    /// assert_eq!(machine.symbols.label(id).address, 0);
    /// assert!(machine.symbols.label(id).constant);
    /// assert!(machine.symbols.label(id).is_defined());
    /// ```
    pub fn record_constant(&mut self, name: &str, value: u32) -> LabelId {
        let id: LabelId = self.symbols.lookup(name);
        if !self.symbols.label(id).gp {
            if self.symbols.label(id).is_defined() {
                self.parse_error("Label is defined for the second time");
                return id;
            }
            self.symbols.label_mut(id).address = i64::from(value);
        }
        // before the uses are resolved: resolving asks whether the symbol is
        // defined, and for a constant equal to 0 only this flag says so
        self.symbols.label_mut(id).constant = true;
        self.finish_definition(id, value, true)
    }

    /// What follows giving a label its value (`finish_definition`): tell
    /// the listing, patch the forward references if `resolve_uses`, and put
    /// a label that is not global among the file's local labels.
    fn finish_definition(&mut self, id: LabelId, address: u32, resolve_uses: bool) -> LabelId {
        let global: bool = self.symbols.label(id).global;
        let label_name: String = self.symbols.label(id).name.clone();
        self.listing_label_definition(address, &label_name, global);
        if resolve_uses {
            self.resolve_label_uses(id);
        }
        if !self.symbols.label(id).global {
            self.symbols.local_labels.insert(0, id);
        }
        id
    }

    /// Make label `name` global (`.globl`), creating it if need be.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::symbol_table::LabelId;
    /// let mut machine: Machine = Machine::new();
    /// let id: LabelId = machine.make_label_global("main");
    /// assert!(machine.symbols.label(id).global);
    /// assert!(!machine.symbols.label(id).is_defined());
    /// ```
    pub fn make_label_global(&mut self, name: &str) -> LabelId {
        let id: LabelId = self.symbols.lookup(name);
        self.symbols.label_mut(id).global = true;
        id
    }

    /// Record that `instruction`, about to be stored, uses the undefined
    /// label `id` (`record_inst_uses_symbol`).  An instruction assembled
    /// into the data segment is stored as a word right away, so the use
    /// keeps its own copy to encode again once the label is known.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::{InstRef, Instruction};
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// use spimulator::opcodes::TOKEN_ADDU_OPCODE;
    /// use spimulator::symbol_table::{LabelId, UseSite};
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let id: LabelId = machine.symbols.lookup("later");
    /// let instruction: InstRef = Instruction::r_type(TOKEN_ADDU_OPCODE, 8, 9, 10).into_ref();
    /// machine.record_inst_uses_symbol(&instruction, id);
    /// assert_eq!(machine.symbols.label(id).uses.len(), 1);
    /// // The use is at the address the instruction is about to be stored at.
    /// assert_eq!(machine.symbols.label(id).uses[0].address, TEXT_BOTTOM);
    /// assert!(matches!(
    ///     machine.symbols.label(id).uses[0].site,
    ///     UseSite::Instruction(_)
    /// ));
    /// ```
    pub fn record_inst_uses_symbol(&mut self, instruction: &InstRef, id: LabelId) {
        let lab_use: LabelUse = if self.asm.data_dir {
            let copy: Instruction = instruction.borrow().clone();
            LabelUse {
                site: UseSite::Instruction(copy.into_ref()),
                address: self.current_data_location(),
            }
        } else {
            LabelUse {
                site: UseSite::Instruction(instruction.clone()),
                address: self.current_text_location(),
            }
        };
        let address: u32 = lab_use.address;
        self.symbols.label_mut(id).uses.push(lab_use);
        let name: String = self.symbols.label(id).name.clone();
        self.listing_forward_ref(address, &name);
    }

    /// Record that the `width`-byte datum at `location` holds the undefined
    /// label `id` plus `offset` (`record_data_uses_symbol`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::symbol_table::{LabelId, UseSite};
    ///
    /// let mut machine: Machine = Machine::new();
    /// let id: LabelId = machine.symbols.lookup("table");
    /// machine.record_data_uses_symbol(0x1001_0000, id, 8, 4);
    /// assert_eq!(machine.symbols.label(id).uses[0].address, 0x1001_0000);
    /// assert!(matches!(
    ///     machine.symbols.label(id).uses[0].site,
    ///     UseSite::Data {
    ///         offset: 8,
    ///         width: 4
    ///     }
    /// ));
    /// ```
    pub fn record_data_uses_symbol(&mut self, location: u32, id: LabelId, offset: i32, width: i32) {
        self.symbols.label_mut(id).uses.push(LabelUse {
            site: UseSite::Data { offset, width },
            address: location,
        });
        let name: String = self.symbols.label(id).name.clone();
        self.listing_forward_ref(location, &name);
    }

    /// Patch every forward reference to the newly defined label `id`
    /// (`resolve_label_uses`), most recent first.  The label is left with
    /// no uses.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::symbol_table::LabelId;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let at: u32 = machine.current_data_location();
    /// let id: LabelId = machine.symbols.lookup("table");
    /// machine.record_data_uses_symbol(at, id, 8, 4);
    /// machine.symbols.label_mut(id).address = 0x1001_0040;
    /// machine.resolve_label_uses(id);
    /// assert_eq!(machine.memory_read_word(at), 0x1001_0048);
    /// assert!(machine.symbols.label(id).uses.is_empty());
    /// ```
    pub fn resolve_label_uses(&mut self, id: LabelId) {
        let uses: Vec<LabelUse> = std::mem::take(&mut self.symbols.label_mut(id).uses);
        let label_address: i64 = self.symbols.label(id).address;
        for lab_use in uses.into_iter().rev() {
            match &lab_use.site {
                UseSite::Data { offset, width } => {
                    let value: i32 = (label_address as i32).wrapping_add(*offset);
                    self.write_data_value(lab_use.address, value, *width);
                }
                UseSite::Instruction(instruction) => {
                    self.resolve_a_label_subtract(instruction, lab_use.address);
                    if lab_use.address >= DATA_BOTTOM && lab_use.address < self.mem.stack_bottom {
                        self.memory_write_word(lab_use.address, instruction.borrow().encode());
                    }
                }
            }
            let name: String = self.symbols.label(id).name.clone();
            let value: i32 = self.symbols.label(id).address as i32;
            self.listing_forward_resolved(lab_use.address, &name, value);
        }
    }

    /// Store the low `width` bytes of `value` at `at`, little-endian, one
    /// byte at a time (`write_data_value`; `at` need not be aligned).
    ///
    /// ```text
    /// write_data_value(at, 0x11223344, 2)    at: 0x44    at + 1: 0x33
    /// ```
    fn write_data_value(&mut self, at: u32, value: i32, width: i32) {
        for i in 0..width {
            let byte: i32 = ((value as u32 >> (8 * i)) & 0xff) as i32;
            self.memory_write_byte(at.wrapping_add(i as u32), byte);
        }
    }

    /// Remove the labels of the file just assembled that are not global,
    /// so the next file cannot see them (`flush_local_labels`).  With
    /// `warn_undefined`, warn on stderr about the ones never defined.  The
    /// labels stay in [`SymbolTable::labels`], so the instructions that
    /// refer to them by index still can.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::symbol_table::LabelId;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.make_label_global("main");
    /// machine.record_label("main", 0x0040_0000, false);
    /// let helper: LabelId = machine.record_label("helper", 0x0040_0010, false);
    /// machine.flush_local_labels(true);
    /// assert!(machine.symbols.find("main").is_some());
    /// assert_eq!(machine.symbols.find("helper"), None);
    /// assert_eq!(machine.symbols.label(helper).name, "helper");
    /// ```
    pub fn flush_local_labels(&mut self, warn_undefined: bool) {
        let locals: Vec<LabelId> = std::mem::take(&mut self.symbols.local_labels);
        for id in locals {
            let name: String = self.symbols.label(id).name.clone();
            let Some(entry) = self.symbols.find(&name) else {
                continue;
            };
            let chain: &mut Vec<LabelId> = &mut self.symbols.chains[hash_name(&name)];
            if let Some(position) = chain.iter().position(|x: &LabelId| *x == entry) {
                chain.remove(position);
                let label: &Label = self.symbols.label(entry);
                if warn_undefined && !label.is_defined() {
                    crate::machine::error(&format!(
                        "Warning: local symbol {} was not defined\n",
                        label.name
                    ));
                }
            }
        }
    }

    /// The address of label `symbol`, or 0 if it is undefined
    /// (`find_symbol_address`).  Like the C engine, this creates the label
    /// if it did not exist.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// let mut machine: Machine = Machine::new();
    /// machine.record_label("main", 0x0040_0020, false);
    /// assert_eq!(machine.find_symbol_address("main"), 0x0040_0020);
    /// assert_eq!(machine.symbols.find("missing"), None);
    /// assert_eq!(machine.find_symbol_address("missing"), 0);
    /// assert!(machine.symbols.find("missing").is_some());
    /// ```
    pub fn find_symbol_address(&mut self, symbol: &str) -> u32 {
        let id: LabelId = self.symbols.lookup(symbol);
        self.symbols.label(id).address as u32
    }

    /// Print every label on stderr (`print_symbols`), in table order: a
    /// `g` before a global one, then the name and the address, as in
    /// `g\tmain at 0x00400024`.
    pub fn print_symbols(&self) {
        let mut text: String = String::new();
        for id in self.symbols.in_table_order() {
            let label: &Label = self.symbols.label(id);
            let prefix: &str = if label.global { "g\t" } else { "\t" };
            text.push_str(&format!(
                "{prefix}{} at 0x{:08x}\n",
                label.name, label.address as u32
            ));
        }
        crate::machine::error(&text);
    }

    /// The names of the undefined labels, one per line, or `None` if every
    /// label is defined (`undefined_symbol_string`).  They come in table
    /// order.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// let mut machine: Machine = Machine::new();
    /// assert_eq!(machine.undefined_symbol_string(), None);
    /// machine.record_label("start", 0x0040_0000, false);
    /// machine.symbols.lookup("main");
    /// machine.symbols.lookup("a");
    /// assert_eq!(machine.undefined_symbol_string(), Some(String::from("a\nmain\n")));
    /// ```
    pub fn undefined_symbol_string(&self) -> Option<String> {
        let mut text: String = String::new();
        for id in self.symbols.in_table_order() {
            let label: &Label = self.symbols.label(id);
            if !label.is_defined() {
                text.push_str(&label.name);
                text.push('\n');
            }
        }
        if text.is_empty() {
            None
        } else {
            Some(text)
        }
    }
}

/// Tests of the private helpers, which a doc test cannot reach.
#[cfg(test)]
mod tests {
    use super::*;

    /// `write_data_value` stores only `width` bytes, low byte first, at an
    /// address that need not be aligned.
    #[test]
    fn write_data_value_is_little_endian_and_unaligned() {
        let mut machine: Machine = Machine::new();
        machine.initialize_world(None, false);
        let at: u32 = machine.current_data_location() + 1;
        machine.write_data_value(at, 0x1122_3344, 2);
        assert_eq!(machine.memory_read_byte(at), 0x44);
        assert_eq!(machine.memory_read_byte(at + 1), 0x33);
        assert_eq!(machine.memory_read_byte(at + 2), 0);
    }
}
