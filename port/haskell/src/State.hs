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
import Opcodes (Opcode)
import Types

kilo, mega :: Int
kilo = 1024
mega = kilo * kilo

-- | Read a cell.
get :: IORef a -> IO a
get = readIORef

-- | Write a cell, evaluating the value first. Long-lived state (registers,
-- HI/LO, segment tops) is written through here, and a lazy write would keep
-- a chain of unevaluated updates alive until something reads the cell.
set :: IORef a -> a -> IO ()
set r v = writeIORef r $! v

-- | Change a cell with a function.
modify :: IORef a -> (a -> a) -> IO ()
modify = modifyIORef'

-- | A token from the scanner (C: the @TOK_*@ enum, plus single characters
-- such as @(@ and @+@, which C returns as their character codes).
data Token
  = TokenEOF
  | TokenNewline
  | TokenInteger
  | TokenIdentifier
  | TokenRegister
  | TokenFloatingPointRegister
  | TokenString
  | TokenFloatingPoint
  | -- | an instruction, pseudo-instruction or directive keyword
    TokenOpcode Opcode
  | -- | punctuation: @* / : ( ) + - > =@
    TokenChar Char
  deriving (Eq, Show)

-- | The value carried by the last token (C: @scan_value@).
data TokenValue = ValueNone | ValueInteger Int32 | ValueString String | ValueFloatingPoint Double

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
    scanStateAtEof :: Bool,
    -- | C: @line_no@
    scanStateLineNo :: Int,
    -- | the current line, for error messages
    scanStateSnapshot :: String,
    scanStateSnapshotLineNo :: Int,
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
data LoadDest = DestinationGeneralPurposeRegister Int | DestinationFloatingPointRegister Int

-- | An event the assembler reports to the @-listing@ trace
-- (C: @asm_event@).  Each carries the source line it happened on.
data AssemblerEvent
  = EventLabelDefinition Word32 String Bool
  | EventTextInstruction Word32 Word32
  | EventDataByte Word32 Int32
  | EventDataHalf Word32 Int32
  | EventDataWord Word32 Int32
  | EventDataDouble Word32 Double
  | EventDataString Word32 Int Bool
  | EventForwardReference Word32 String
  | EventForwardResolved Word32 String Int32

-- | The whole machine.
data Spim = Spim
  { -- spim.c: command-line options
    optionBare :: IORef Bool,
    optionAcceptPseudo :: IORef Bool,
    optionDelayedBranches :: IORef Bool,
    optionDelayedLoads :: IORef Bool,
    optionQuiet :: IORef Bool,
    optionMappedIO :: IORef Bool,
    spimReturnValue :: IORef Int32,
    forceBreak :: IORef Bool,
    -- | text, data, data limit, stack, stack limit, ktext, kdata, kdata limit
    initialSizes :: IORef (Int, Int, Int, Int, Int, Int, Int, Int),
    -- memory.c and registers.h: the registers
    generalPurposeRegisters :: IOUArray Int Int32,
    registerMultiplyDivideHigh :: IORef Int32,
    registerMultiplyDivideLow :: IORef Int32,
    registerProgramCounter :: IORef Word32,
    -- | the 32 FP registers as raw words; a double is two of them
    floatingPointRegisters :: IOUArray Int Word32,
    -- | coprocessor registers, 4 x 32
    coprocessorRegisters :: IOUArray Int Int32,
    -- | coprocessor control registers, 4 x 32
    coprocessorControl :: IOUArray Int Int32,
    -- run.c and instruction.h: exceptions
    exceptionOccurred :: IORef Bool,
    firstBadException :: IORef Int,
    runningInDelaySlot :: IORef Bool,
    delayedLoad1 :: IORef (Maybe (LoadDest, Int32)),
    delayedLoad2 :: IORef (Maybe (LoadDest, Int32)),
    -- | the CP0 timer's next tick, in microseconds
    timerDeadline :: IORef Integer,
    -- memory.c: the five segments
    textSegment :: IORef (IOArray Int (Maybe InstructionRef)),
    textTop :: IORef Word32,
    kernelTextSegment :: IORef (IOArray Int (Maybe InstructionRef)),
    kernelTextTop :: IORef Word32,
    dataSegment :: IORef (IOUArray Int Word8),
    dataTop :: IORef Word32,
    stackSegment :: IORef (IOUArray Int Word8),
    stackBottom :: IORef Word32,
    kernelDataSegment :: IORef (IOUArray Int Word8),
    kernelDataTop :: IORef Word32,
    globalPointerMidpoint :: IORef Word32,
    dataSizeLimit :: IORef Int,
    stackSizeLimit :: IORef Int,
    kernelDataSizeLimit :: IORef Int,
    -- memory.c: memory-mapped IO
    receiverControl :: IORef Word32,
    receiverBuffer :: IORef Int,
    receiverTimer :: IORef Int,
    transmitterControl :: IORef Word32,
    transmitterBuffer :: IORef Int,
    transmitterTimer :: IORef Int,
    -- data.c
    nextDataLocation :: IORef Word32,
    nextKernelDataLocation :: IORef Word32,
    dataInKernel :: IORef Bool,
    nextGlobalPointerItemAddress :: IORef Word32,
    dataAutoAlign :: IORef Bool,
    dataStoreDepth :: IORef Int,
    -- instruction.c
    textInKernel :: IORef Bool,
    nextTextLocation :: IORef Word32,
    nextKernelTextLocation :: IORef Word32,
    cachedBreakInstruction :: IORef (Maybe InstructionRef),
    -- | Nothing: inactive; Just text: the source annotation for emitted code
    emitSource :: IORef (Maybe (Maybe String)),
    -- symbol-table.c

    -- | 8191 hash buckets, newest first
    labelTable :: IOArray Int [Label],
    localLabels :: IORef [Label],
    labelCounter :: IORef Int,
    -- spim-utils.c

    -- | newest first
    breakpoints :: IORef [(Word32, InstructionRef)],
    -- scanner.c
    scanner :: IORef ScanState,
    scannerStack :: IORef [ScanState],
    scanValue :: IORef TokenValue,
    -- parser.c and pseudo-op.c
    dataDirective :: IORef Bool,
    textDirective :: IORef Bool,
    parseErrorOccurred :: IORef Bool,
    parseErrorsSeen :: IORef Int,
    inputFileName :: IORef (Maybe String),
    nullTerm :: IORef Bool,
    autoAlign :: IORef Bool,
    thisLineLabels :: IORef [Label],
    expressionUnresolvedLabel :: IORef (Maybe Label),
    -- | the statements being built, newest first
    astScope :: IORef [Node],
    dataDirectiveLine :: IORef Int,
    printAstFlag :: IORef Bool,
    printAstOnly :: IORef Bool,
    showExpansionFlag :: IORef Bool,
    printAstJsonFlag :: IORef Bool,
    -- assembler-event.c: the -listing observer
    assemblerObserver :: IORef (Maybe (AssemblerEvent -> Int -> IO ()))
  }

-- | A fresh machine, before @initialize_world@.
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
  pure Spim {..}
