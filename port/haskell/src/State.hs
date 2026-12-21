{-# LANGUAGE RecordWildCards #-}

-- | All of the simulator's changeable state, in one record.
--
-- The C engine keeps its state in global variables spread over a dozen
-- files.  Haskell has no mutable globals, so the state lives here instead:
-- one 'Spim' record of mutable cells ('IORef' for a single value,
-- 'IOUArray' for a register file or a memory segment).  Every function that
-- reads or changes the machine takes the record as its first argument,
-- conventionally named @s@.
--
-- The fields are grouped by the C file whose globals they replace.
module State
  ( Spim (..),
    Token (..),
    TokenValue (..),
    ScanState (..),
    ScanItem (..),
    PositionedItem (..),
    LoadDest (..),
    AssemblerEvent (..),
    Expansion (..),
    newSpim,
    initialScanState,
    get,
    set,
    modify,
    kilo,
    mega,
  )
where

import Ast (Node)
import Data.Array.IO (IOArray, IOUArray, newArray)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.Int (Int32)
import Data.Word (Word32, Word8)
import ExplainTypes (Teaching, initialTeaching)
import Opcodes (Opcode)
import Types

-- | Sizes in bytes: 1024 and 1024 squared (C: @K@ and @M@).
--
-- >>> (kilo, mega)
-- (1024,1048576)
kilo, mega :: Int
kilo = 1024
mega = kilo * kilo

-- | Read a cell.
--
-- >>> cell :: IORef Int <- newIORef 7
-- >>> get cell
-- 7
get :: IORef a -> IO a
get = readIORef

-- | Write a cell, evaluating the value first. Long-lived state (registers,
-- HI/LO, segment tops) is written through here, and a lazy write would keep
-- a chain of unevaluated updates alive until something reads the cell.
--
-- >>> cell :: IORef Int <- newIORef 7
-- >>> set cell 8
-- >>> get cell
-- 8
set :: IORef a -> a -> IO ()
set r v = writeIORef r $! v

-- | Change a cell with a function.
--
-- >>> cell :: IORef Int <- newIORef 7
-- >>> modify cell (* 6)
-- >>> get cell
-- 42
modify :: IORef a -> (a -> a) -> IO ()
modify = modifyIORef'

-- | A token from the scanner (C: the @TOK_*@ enum, plus single characters
-- such as @(@ and @+@, which C returns as their character codes).
--
-- >>> TokenChar '(' == TokenChar '('
-- True
-- >>> TokenInteger
-- TokenInteger
data Token
  = -- | the end of the input
    TokenEOF
  | -- | the end of a line
    TokenNewline
  | -- | an integer literal; its value is a 'ValueInteger'
    TokenInteger
  | -- | a name that is not a keyword or a register; its text is a 'ValueString'
    TokenIdentifier
  | -- | a general register (@$t0@, @$8@); its number is a 'ValueInteger'
    TokenRegister
  | -- | a floating-point register (@$f12@); its number is a 'ValueInteger'
    TokenFloatingPointRegister
  | -- | a quoted string; its text, escapes decoded, is a 'ValueString'
    TokenString
  | -- | a floating-point literal; its value is a 'ValueFloatingPoint'
    TokenFloatingPoint
  | -- | an instruction, pseudo-instruction or directive keyword
    TokenOpcode Opcode
  | -- | punctuation: @* / : ( ) + - > =@
    TokenChar Char
  deriving (Eq, Show)

-- | The value carried by the last token (C: @scan_value@).
data TokenValue
  = -- | the token carries no value
    ValueNone
  | -- | an integer, a register number or a character code
    ValueInteger Int32
  | -- | an identifier's or a string literal's text
    ValueString String
  | -- | a floating-point literal's value
    ValueFloatingPoint Double

-- | One slot of the scanner's three-token look-ahead buffer.
data ScanItem = ScanItem Token TokenValue

-- | A look-ahead slot with the 1-based columns its token spans on its line:
-- its first character, and just past its last.
data PositionedItem = PositionedItem ScanItem Int Int

-- | Everything the scanner remembers (C: the statics of scanner.c).  It is
-- one immutable value in one 'IORef', so saving and restoring the whole
-- scanner, as the REPL does, is just keeping a copy.
data ScanState = ScanState
  { -- | the input not yet read into the line buffer
    scanStateInput :: String,
    -- | the current line (C: @line_buf@)
    scanStateLine :: String,
    -- | the part of the line not yet scanned
    scanStateRest :: String,
    -- | the input is used up
    scanStateAtEof :: Bool,
    -- | C: @line_no@
    scanStateLineNo :: Int,
    -- | the current line, for error messages
    scanStateSnapshot :: String,
    -- | the line number of 'scanStateSnapshot'
    scanStateSnapshotLineNo :: Int,
    -- | 'scanStateSnapshot' holds the current line
    scanStateSnapshotSaved :: Bool,
    -- | classify the next identifier as TOK_ID
    scanStateForceIdentifier :: Bool,
    -- | the look-ahead buffer, at most three
    scanStateTokens :: [PositionedItem],
    -- | the line the statement being parsed starts on (C: @statement_line_no@)
    scanStateStatementLineNo :: Int,
    -- | the 1-based column of the statement's first token
    -- (C: @statement_column_begin@)
    scanStateStatementColumnBegin :: Int,
    -- | the 1-based column just past the last token taken
    -- (C: @last_token_column_end@)
    scanStateLastTokenColumnEnd :: Int,
    -- | the next token taken starts a statement: at a line's start, and
    -- after a label definition (C: @at_statement_start@)
    scanStateAtStatementStart :: Bool
  }

-- | A scanner reading the given text.
--
-- >>> scanStateLineNo (initialScanState "li $v0, 10\n")
-- 1
-- >>> scanStateInput (initialScanState "li $v0, 10\n")
-- "li $v0, 10\n"
initialScanState :: String -> ScanState
initialScanState input =
  ScanState
    { scanStateInput = input,
      scanStateLine = "",
      scanStateRest = "",
      scanStateAtEof = False,
      scanStateLineNo = 1,
      scanStateSnapshot = "",
      scanStateSnapshotLineNo = 0,
      scanStateSnapshotSaved = False,
      scanStateForceIdentifier = False,
      scanStateTokens = [],
      scanStateStatementLineNo = 1,
      scanStateStatementColumnBegin = 0,
      scanStateLastTokenColumnEnd = 0,
      scanStateAtStatementStart = True
    }

-- | Where a delayed load will write: a general or a floating-point
-- register (C: a @reg_word*@ pointing into either file).
data LoadDest
  = -- | general register @n@
    DestinationGeneralPurposeRegister Int
  | -- | floating-point register @n@, as a raw word
    DestinationFloatingPointRegister Int

-- | An event the assembler reports to the @-listing@ trace
-- (C: @asm_event@).  Each carries the source line it happened on.
data AssemblerEvent
  = -- | a label was defined: its address, its name, and whether it is global
    EventLabelDefinition Word32 String Bool
  | -- | an instruction was stored: its address and its encoding
    EventTextInstruction Word32 Word32
  | -- | a @.byte@ was stored: its address and value
    EventDataByte Word32 Int32
  | -- | a @.half@ was stored: its address and value
    EventDataHalf Word32 Int32
  | -- | a @.word@ was stored: its address and value
    EventDataWord Word32 Int32
  | -- | a @.double@ was stored: its address and value
    EventDataDouble Word32 Double
  | -- | a string was stored: its address, its length, and whether it is
    -- null-terminated
    EventDataString Word32 Int Bool
  | -- | a label was used before its definition: the using address and the name
    EventForwardReference Word32 String
  | -- | a forward reference was patched: the using address, the name and the
    -- label's value
    EventForwardResolved Word32 String Int32

-- | The source instruction being emitted and the instructions it became,
-- for 'Assemble.expansionEnd' (C: the @expansion_*@ statics of
-- instruction.c).
data Expansion = Expansion
  { -- | how deeply 'Assemble.expansionBegin' calls are nested
    expansionDepth :: Int,
    -- | the mnemonic written, when the opcode table knows it
    expansionMnemonic :: Maybe String,
    -- | the mnemonic is a pseudo-instruction
    expansionIsPseudo :: Bool,
    -- | the instructions stored for it, the last one first; at most 16
    expansionInstructions :: [InstructionRef]
  }

-- | The whole machine.
data Spim = Spim
  { -- spim.c: command-line options

    -- | @-bare@: a bare machine.  Pseudo-instructions are not recognized, an
    -- immediate too large for its field is not expanded, the data segment
    -- has no @$gp@ area and memory-mapped IO is not polled
    optionBare :: IORef Bool,
    -- | accept pseudo-instructions (@-pseudo@ / @-nopseudo@)
    optionAcceptPseudo :: IORef Bool,
    -- | @-delayed_branches@: a branch takes effect after the next instruction
    optionDelayedBranches :: IORef Bool,
    -- | @-delayed_loads@: a load's value arrives one instruction late
    optionDelayedLoads :: IORef Bool,
    -- | @-quiet@: do not print a message for an exception
    optionQuiet :: IORef Bool,
    -- | @-mapped_io@: the console is the memory-mapped device
    optionMappedIO :: IORef Bool,
    -- | the exit status the program asked for (C: @spim_return_value@)
    spimReturnValue :: IORef Int32,
    -- | stop the run loop at the next instruction (C: @force_break@);
    -- nothing in this port sets it
    forceBreak :: IORef Bool,
    -- | text, data, data limit, stack, stack limit, ktext, kdata, kdata limit
    initialSizes :: IORef (Int, Int, Int, Int, Int, Int, Int, Int),
    -- memory.c and registers.h: the registers

    -- | the 32 general registers (C: @R@)
    generalPurposeRegisters :: IOUArray Int Int32,
    -- | the HI register
    registerMultiplyDivideHigh :: IORef Int32,
    -- | the LO register
    registerMultiplyDivideLow :: IORef Int32,
    -- | the program counter (C: @PC@)
    registerProgramCounter :: IORef Word32,
    -- | the 32 FP registers as raw words; a double is two of them
    floatingPointRegisters :: IOUArray Int Word32,
    -- | coprocessor registers, 4 x 32
    coprocessorRegisters :: IOUArray Int Int32,
    -- | coprocessor control registers, 4 x 32
    coprocessorControl :: IOUArray Int Int32,
    -- run.c and instruction.h: exceptions

    -- | an exception was raised and not yet handled (C: @exception_occurred@)
    exceptionOccurred :: IORef Bool,
    -- | the code of the first exception that was not an interrupt, a system
    -- call or a breakpoint; -1 if there has been none
    firstBadException :: IORef Int,
    -- | the instruction being run is in a branch's delay slot
    runningInDelaySlot :: IORef Bool,
    -- | the load the last instruction made, which the next instruction does
    -- not see (delayed loads only)
    delayedLoad1 :: IORef (Maybe (LoadDest, Int32)),
    -- | the load made one instruction earlier, written to its register
    -- before the next instruction runs
    delayedLoad2 :: IORef (Maybe (LoadDest, Int32)),
    -- | the CP0 timer's next tick, in microseconds
    timerDeadline :: IORef Integer,
    -- memory.c: the five segments

    -- | the user text segment, one cell per instruction
    textSegment :: IORef (IOArray Int (Maybe InstructionRef)),
    -- | the address just past the user text segment
    textTop :: IORef Word32,
    -- | the kernel text segment, one cell per instruction
    kernelTextSegment :: IORef (IOArray Int (Maybe InstructionRef)),
    -- | the address just past the kernel text segment
    kernelTextTop :: IORef Word32,
    -- | the user data segment's bytes
    dataSegment :: IORef (IOUArray Int Word8),
    -- | the address just past the user data segment
    dataTop :: IORef Word32,
    -- | the stack segment's bytes; it grows downward
    stackSegment :: IORef (IOUArray Int Word8),
    -- | the lowest address of the stack segment
    stackBottom :: IORef Word32,
    -- | the kernel data segment's bytes
    kernelDataSegment :: IORef (IOUArray Int Word8),
    -- | the address just past the kernel data segment
    kernelDataTop :: IORef Word32,
    -- | the middle of the small data area, which @$gp@ points at
    globalPointerMidpoint :: IORef Word32,
    -- | the size the user data segment may grow to, in bytes
    dataSizeLimit :: IORef Int,
    -- | the size the stack segment may grow to, in bytes
    stackSizeLimit :: IORef Int,
    -- | the size the kernel data segment may grow to, in bytes
    kernelDataSizeLimit :: IORef Int,
    -- memory.c: memory-mapped IO

    -- | the keyboard's control register (ready and interrupt-enable bits)
    receiverControl :: IORef Word32,
    -- | the character the keyboard last delivered
    receiverBuffer :: IORef Int,
    -- | memory-mapped IO checks left before the keyboard is polled again
    receiverTimer :: IORef Int,
    -- | the display's control register (ready and interrupt-enable bits)
    transmitterControl :: IORef Word32,
    -- | the character the display is writing
    transmitterBuffer :: IORef Int,
    -- | memory-mapped IO checks left before the display is ready again
    transmitterTimer :: IORef Int,
    -- data.c

    -- | where the next user data item goes (C: @next_data_pc@)
    nextDataLocation :: IORef Word32,
    -- | where the next kernel data item goes (C: @next_k_data_pc@)
    nextKernelDataLocation :: IORef Word32,
    -- | data items go to the kernel data segment (after @.kdata@)
    dataInKernel :: IORef Bool,
    -- | where the next small-data item goes (C: @next_gp_item_addr@)
    nextGlobalPointerItemAddress :: IORef Word32,
    -- | align each data item to its size (C: @auto_alignment@)
    dataAutoAlign :: IORef Bool,
    -- | how deeply the store functions are nested, so only the outermost one
    -- reports to the observer
    dataStoreDepth :: IORef Int,
    -- instruction.c

    -- | instructions go to the kernel text segment (after @.ktext@)
    textInKernel :: IORef Bool,
    -- | where the next user instruction goes (C: @next_text_pc@)
    nextTextLocation :: IORef Word32,
    -- | where the next kernel instruction goes (C: @next_k_text_pc@)
    nextKernelTextLocation :: IORef Word32,
    -- | the @break 1@ instruction that breakpoints store, built once
    cachedBreakInstruction :: IORef (Maybe InstructionRef),
    -- | Nothing: inactive; Just text: the source annotation for emitted code
    emitSource :: IORef (Maybe (Maybe String)),
    -- | the pseudo-instruction or expanded instruction being emitted
    expansion :: IORef Expansion,
    -- symbol-table.c

    -- | 8191 hash buckets, newest first
    labelTable :: IOArray Int [Label],
    -- | labels to forget at the end of the file (not @.globl@)
    localLabels :: IORef [Label],
    -- | the next 'Types.labelIdentifier'
    labelCounter :: IORef Int,
    -- spim-utils.c

    -- | newest first
    breakpoints :: IORef [(Word32, InstructionRef)],
    -- scanner.c

    -- | the scanner's state
    scanner :: IORef ScanState,
    -- | saved scanners, innermost first (the REPL scans a command while a file's
    -- scanner is kept)
    scannerStack :: IORef [ScanState],
    -- | the value of the token last taken (C: @scan_value@)
    scanValue :: IORef TokenValue,
    -- parser.c and pseudo-op.c

    -- | the assembler is in a data segment (C: @data_dir@)
    dataDirective :: IORef Bool,
    -- | the assembler is in a text segment (C: @text_dir@)
    textDirective :: IORef Bool,
    -- | the statement being parsed had an error
    parseErrorOccurred :: IORef Bool,
    -- | how many parse errors the file has had
    parseErrorsSeen :: IORef Int,
    -- | the name of the file being assembled; with none, messages say
    -- @(input)@ or @(stdin)@
    inputFileName :: IORef (Maybe String),
    -- | the string directive being parsed is @.asciiz@
    nullTerm :: IORef Bool,
    -- | the parser's copy of the alignment switch (@.align 0@ turns it off)
    autoAlign :: IORef Bool,
    -- | labels defined on the current line, waiting for the address of the item
    -- that follows
    thisLineLabels :: IORef [Label],
    -- | the first undefined label the last expression named, if any
    expressionUnresolvedLabel :: IORef (Maybe Label),
    -- | the statements being built, newest first
    astScope :: IORef [Node],
    -- | the line of the data directive being parsed; nothing in this port
    -- reads or writes it
    dataDirectiveLine :: IORef Int,
    -- | @-print-ast@: print each file's syntax tree
    printAstFlag :: IORef Bool,
    -- | print the tree and do not assemble
    printAstOnly :: IORef Bool,
    -- | @-show-expansion@: print what each pseudo-instruction expands to
    showExpansionFlag :: IORef Bool,
    -- | @-print-ast-json@: print the tree as JSON
    printAstJsonFlag :: IORef Bool,
    -- assembler-event.c: the -listing observer

    -- | the @-listing@ callback: an event and its source line
    assemblerObserver :: IORef (Maybe (AssemblerEvent -> Int -> IO ())),
    -- explain.c, explain-views.c and explain-source.c: the teaching mode

    -- | the teaching mode's flags, scanned files and session
    teaching :: IORef Teaching
  }

-- | A fresh machine, before @initialize_world@.
--
-- >>> machine :: Spim <- newSpim
-- >>> get (optionAcceptPseudo machine)
-- True
-- >>> get (registerProgramCounter machine)
-- 0
newSpim :: IO Spim
newSpim = do
  -- spim.c: command-line options
  optionBare :: IORef Bool <- newIORef False
  optionAcceptPseudo :: IORef Bool <- newIORef True
  optionDelayedBranches :: IORef Bool <- newIORef False
  optionDelayedLoads :: IORef Bool <- newIORef False
  optionQuiet :: IORef Bool <- newIORef False
  optionMappedIO :: IORef Bool <- newIORef False
  spimReturnValue :: IORef Int32 <- newIORef 0
  forceBreak :: IORef Bool <- newIORef False
  initialSizes :: IORef (Int, Int, Int, Int, Int, Int, Int, Int) <- newIORef (256 * kilo, 256 * kilo, mega, 64 * kilo, 256 * kilo, 64 * kilo, 64 * kilo, mega)
  -- memory.c and registers.h: the registers
  generalPurposeRegisters :: IOUArray Int Int32 <- newArray (0, 31) 0
  registerMultiplyDivideHigh :: IORef Int32 <- newIORef 0
  registerMultiplyDivideLow :: IORef Int32 <- newIORef 0
  registerProgramCounter :: IORef Word32 <- newIORef 0
  floatingPointRegisters :: IOUArray Int Word32 <- newArray (0, 31) 0
  coprocessorRegisters :: IOUArray Int Int32 <- newArray (0, 127) 0
  coprocessorControl :: IOUArray Int Int32 <- newArray (0, 127) 0
  -- run.c and instruction.h: exceptions
  exceptionOccurred :: IORef Bool <- newIORef False
  firstBadException :: IORef Int <- newIORef (-1)
  runningInDelaySlot :: IORef Bool <- newIORef False
  delayedLoad1 :: IORef (Maybe (LoadDest, Int32)) <- newIORef Nothing
  delayedLoad2 :: IORef (Maybe (LoadDest, Int32)) <- newIORef Nothing
  timerDeadline :: IORef Integer <- newIORef 0
  -- memory.c: the five segments
  textSegment :: IORef (IOArray Int (Maybe InstructionRef)) <- newIORef =<< newArray (0, 0) Nothing
  textTop :: IORef Word32 <- newIORef 0
  kernelTextSegment :: IORef (IOArray Int (Maybe InstructionRef)) <- newIORef =<< newArray (0, 0) Nothing
  kernelTextTop :: IORef Word32 <- newIORef 0
  dataSegment :: IORef (IOUArray Int Word8) <- newIORef =<< newArray (0, 0) 0
  dataTop :: IORef Word32 <- newIORef 0
  stackSegment :: IORef (IOUArray Int Word8) <- newIORef =<< newArray (0, 0) 0
  stackBottom :: IORef Word32 <- newIORef 0
  kernelDataSegment :: IORef (IOUArray Int Word8) <- newIORef =<< newArray (0, 0) 0
  kernelDataTop :: IORef Word32 <- newIORef 0
  globalPointerMidpoint :: IORef Word32 <- newIORef 0
  dataSizeLimit :: IORef Int <- newIORef 0
  stackSizeLimit :: IORef Int <- newIORef 0
  kernelDataSizeLimit :: IORef Int <- newIORef 0
  -- memory.c: memory-mapped IO
  receiverControl :: IORef Word32 <- newIORef 0
  receiverBuffer :: IORef Int <- newIORef 0
  receiverTimer :: IORef Int <- newIORef 0
  transmitterControl :: IORef Word32 <- newIORef 1
  transmitterBuffer :: IORef Int <- newIORef 0
  transmitterTimer :: IORef Int <- newIORef 0
  -- data.c
  nextDataLocation :: IORef Word32 <- newIORef 0
  nextKernelDataLocation :: IORef Word32 <- newIORef 0
  dataInKernel :: IORef Bool <- newIORef False
  nextGlobalPointerItemAddress :: IORef Word32 <- newIORef 0
  dataAutoAlign :: IORef Bool <- newIORef True
  dataStoreDepth :: IORef Int <- newIORef 0
  -- instruction.c
  textInKernel :: IORef Bool <- newIORef False
  nextTextLocation :: IORef Word32 <- newIORef 0
  nextKernelTextLocation :: IORef Word32 <- newIORef 0
  cachedBreakInstruction :: IORef (Maybe InstructionRef) <- newIORef Nothing
  emitSource :: IORef (Maybe (Maybe String)) <- newIORef Nothing
  expansion :: IORef Expansion <- newIORef Expansion {expansionDepth = 0, expansionMnemonic = Nothing, expansionIsPseudo = False, expansionInstructions = []}
  -- symbol-table.c
  labelTable :: IOArray Int [Label] <- newArray (0, 8190) []
  localLabels :: IORef [Label] <- newIORef []
  labelCounter :: IORef Int <- newIORef 0
  -- spim-utils.c
  breakpoints :: IORef [(Word32, InstructionRef)] <- newIORef []
  -- scanner.c
  scanner :: IORef ScanState <- newIORef (initialScanState "")
  scannerStack :: IORef [ScanState] <- newIORef []
  scanValue :: IORef TokenValue <- newIORef ValueNone
  -- parser.c and pseudo-op.c
  dataDirective :: IORef Bool <- newIORef False
  textDirective :: IORef Bool <- newIORef True
  parseErrorOccurred :: IORef Bool <- newIORef False
  parseErrorsSeen :: IORef Int <- newIORef 0
  inputFileName :: IORef (Maybe String) <- newIORef Nothing
  nullTerm :: IORef Bool <- newIORef False
  autoAlign :: IORef Bool <- newIORef True
  thisLineLabels :: IORef [Label] <- newIORef []
  expressionUnresolvedLabel :: IORef (Maybe Label) <- newIORef Nothing
  astScope :: IORef [Node] <- newIORef []
  dataDirectiveLine :: IORef Int <- newIORef 0
  printAstFlag :: IORef Bool <- newIORef False
  printAstOnly :: IORef Bool <- newIORef False
  showExpansionFlag :: IORef Bool <- newIORef False
  printAstJsonFlag :: IORef Bool <- newIORef False
  -- assembler-event.c: the -listing observer
  assemblerObserver :: IORef (Maybe (AssemblerEvent -> Int -> IO ())) <- newIORef Nothing
  -- explain.c, explain-views.c and explain-source.c: the teaching mode
  teaching :: IORef Teaching <- newIORef initialTeaching
  pure Spim {..}
