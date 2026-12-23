-- | The teaching mode's data: what its four modules share, and the
-- session state the machine keeps in one 'IORef' ('State.teaching').
--
-- In C these are the types of include/explain.h, include/explain-internal.h
-- and the static variables of src/explain-source.c, src/explain.c and
-- src/explain-views.c.  Here they are plain immutable values: the session
-- is one 'Teaching' record, replaced as a whole when a step changes it.
module ExplainTypes
  ( -- * Choices the flags make
    ExplainEncoding (..),
    ExplainPractice (..),

    -- * The source files (explain-source.c)
    Kept (..),
    SourceLine (..),
    emptySourceLine,
    SymbolRow (..),
    SourceFile (..),

    -- * An instruction as a statement (explain-internal.h)
    OperandKind (..),
    Operand (..),
    zeroOperand,
    Statement (..),
    emptyStatement,
    operandAt,
    statementCount,
    StatementKind (..),

    -- * A step (explain.c, explain-views.c)
    Snapshot (..),
    emptySnapshot,
    RegisterFact (..),
    ViewDepth (..),
    StackPicture (..),
    StepFacts (..),

    -- * The session
    Teaching (..),
    initialTeaching,
  )
where

import Data.Array (Array)
import Data.Array.Unboxed (UArray, listArray)
import Data.Int (Int32)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Word (Word32)
import Types (Instruction)

-- | The encoding view shown after a step (C: @explain_encoding_choice@).
--
-- >>> EncodingBox == EncodingDecode
-- False
data ExplainEncoding
  = -- | none at levels 1 and 2, the box at 3, the decode frames at 4
    EncodingByLevel
  | -- | none
    EncodingOff
  | -- | the field box
    EncodingBox
  | -- | the decode frames
    EncodingDecode
  deriving (Eq, Show)

-- | The practice view (C: @explain_practice_choice@).
--
-- >>> PracticeMarked /= PracticeOff
-- True
data ExplainPractice
  = -- | the narration, not the practice view
    PracticeOff
  | -- | a debugger's display with what changed marked
    PracticeMarked
  | -- | a debugger's display with nothing marked
    PracticeUnmarked
  deriving (Eq, Show)

-- | A name the scan of a file kept: a label or a routine.  C compares these
-- by pointer, so two labels with the same text in different places are
-- different; here the file and the order of keeping say which one it is.
--
-- >>> Kept 1 3 "main" == Kept 1 3 "main"
-- True
-- >>> Kept 1 3 "main" == Kept 2 3 "main"
-- False
data Kept = Kept
  { -- | the file the name was kept from
    keptFile :: Int,
    -- | its place among the names that file kept
    keptSerial :: Int,
    -- | the name
    keptText :: String
  }
  deriving (Eq, Show)

-- | What an instruction on one source line belongs to (C: @line_record@).
data SourceLine = SourceLine
  { -- | the first line of the statement comment that heads the group
    sourceLineHeading :: Maybe String,
    -- | that comment's line number, or 0
    sourceLineHeadingLine :: Int,
    -- | the line of the @-.@ that opens the bracket the line is in, or 0
    sourceLineStatementLine :: Int,
    -- | the label defined on the line or the label-only lines above it
    sourceLineLabel :: Maybe Kept,
    -- | the routine the line is in
    sourceLineRoutine :: Maybe Kept,
    -- | the line's text, without its newline
    sourceLineText :: Maybe String
  }

-- | A line with nothing recorded.
--
-- >>> sourceLineHeadingLine emptySourceLine
-- 0
emptySourceLine :: SourceLine
emptySourceLine =
  SourceLine
    { sourceLineHeading = Nothing,
      sourceLineHeadingLine = 0,
      sourceLineStatementLine = 0,
      sourceLineLabel = Nothing,
      sourceLineRoutine = Nothing,
      sourceLineText = Nothing
    }

-- | One row of a SYMBOL TABLE comment block (C: @symbol_row@): in the
-- routine, the storage written as the location (spaces removed) holds the
-- C variable.
data SymbolRow = SymbolRow
  { -- | the routine the table belongs to
    symbolRowRoutine :: String,
    -- | the storage, without spaces (@-8($fp)@)
    symbolRowLocation :: String,
    -- | the C variable
    symbolRowName :: String
  }

-- | One scanned file (C: @source_file@).
data SourceFile = SourceFile
  { -- | the exception handler or the code that calls main
    sourceFileStartup :: Bool,
    -- | the lines, from 1
    sourceFileLines :: Array Int SourceLine,
    -- | the SYMBOL TABLE rows, the last one in the file first
    sourceFileRows :: [SymbolRow],
    -- | each bracket's C statement, by the line of its @-.@
    sourceFileStatements :: Map Int String
  }

-- | What an operand is (C: @operand_kind@).
data OperandKind
  = -- | @$t0@
    OperandRegister
  | -- | @10@, @0x1f@, @'a'@
    OperandNumber
  | -- | @-8($fp)@, @($t0)@, @label($t0)@
    OperandMemory
  | -- | a name, or name+constant; also anything else
    OperandLabel
  deriving (Eq, Show)

-- | One operand (C: @operand@).
data Operand = Operand
  { operandKind :: OperandKind,
    -- | as written, without spaces
    operandText :: String,
    -- | a register's number; a memory operand's base, or -1
    operandRegister :: Int,
    -- | a number's value; a memory operand's offset
    operandNumber :: Int32,
    -- | a memory operand's label before @(@, or ""
    operandLabel :: String
  }
  deriving (Show)

-- | The operand C's zeroed memory holds where a statement has none.
--
-- >>> operandKind zeroOperand
-- OperandRegister
zeroOperand :: Operand
zeroOperand =
  Operand
    { operandKind = OperandRegister,
      operandText = "",
      operandRegister = 0,
      operandNumber = 0,
      operandLabel = ""
    }

-- | One instruction as its mnemonic and operands (C: @statement@).
data Statement = Statement
  { statementMnemonic :: String,
    statementOperands :: [Operand]
  }
  deriving (Show)

-- | No mnemonic and no operands.
--
-- >>> statementCount emptyStatement
-- 0
emptyStatement :: Statement
emptyStatement = Statement {statementMnemonic = "", statementOperands = []}

-- | Operand @n@, counting from 0; past the last, the zeroed operand C reads.
--
-- >>> operandText (operandAt emptyStatement 2)
-- ""
operandAt :: Statement -> Int -> Operand
operandAt statement n = case drop n (statementOperands statement) of
  operand : _ | n >= 0 -> operand
  _ -> zeroOperand

-- | How many operands a statement has.
--
-- >>> statementCount (Statement "jr" [zeroOperand])
-- 1
statementCount :: Statement -> Int
statementCount = length . statementOperands

-- | What kind of step a statement is (C: @statement_kind@).
data StatementKind
  = StatementPlain
  | StatementStore
  | StatementBranch
  | StatementGoto
  | StatementCall
  | StatementReturn
  | StatementSyscall
  | StatementUnknown
  deriving (Eq, Show)

-- | The state @explain_before@ records (C: @explain_snapshot@).
data Snapshot = Snapshot
  { snapshotRegisters :: UArray Int Int32,
    snapshotHigh :: Int32,
    snapshotLow :: Int32,
    snapshotProgramCounter :: Word32,
    snapshotHasMemory :: Bool,
    snapshotMemoryAddress :: Word32,
    snapshotMemoryValue :: Int32
  }

-- | Every register 0.
--
-- >>> snapshotProgramCounter emptySnapshot
-- 0
emptySnapshot :: Snapshot
emptySnapshot =
  Snapshot
    { snapshotRegisters = listArray (0, 31) (replicate 32 0),
      snapshotHigh = 0,
      snapshotLow = 0,
      snapshotProgramCounter = 0,
      snapshotHasMemory = False,
      snapshotMemoryAddress = 0,
      snapshotMemoryValue = 0
    }

-- | A register a step read or wrote (C: @register_fact@).
data RegisterFact = RegisterFact
  { registerFactNumber :: Int,
    registerFactBefore :: Int32,
    registerFactAfter :: Int32
  }

-- | How far a step has been shown (C: @view_depth@): the three narration
-- levels, then the two encoding views.
data ViewDepth = DepthC | DepthInstruction | DepthMachine | DepthBox | DepthDecode
  deriving (Eq, Ord, Show)

-- | The pictures of the stack, each drawn once in a session, then only for
-- @more@.
data StackPicture
  = -- | @$sp@ moved down
    PictureGrowth
  | -- | @$sp@ moved up
    PictureRelease
  | -- | @$fp@ was set up
    PictureFrame
  deriving (Eq, Ord, Show)

-- | What one instruction did (C: @step_facts@).
data StepFacts = StepFacts
  { factsInstruction :: Instruction,
    factsProgramCounter :: Word32,
    factsNextProgramCounter :: Word32,
    -- | how many times the instruction has now run
    factsExecutionCount :: Int,
    factsFile :: Int,
    -- | 0 when it has no source line
    factsLine :: Int,
    -- | the source line parsed
    factsHasSource :: Bool,
    -- | the instruction as the student wrote it
    factsSourceText :: String,
    factsSource :: Statement,
    -- | the last real instruction its source line became
    factsEndsLine :: Bool,
    -- | its 1-based place among them
    factsPart :: Int,
    -- | how many real instructions the line became
    factsPartCount :: Int,
    -- | the source line is a pseudo-instruction
    factsFromPseudo :: Bool,
    factsRealText :: String,
    factsReal :: Statement,
    -- | the real instruction's operands could be rebuilt
    factsHasReal :: Bool,
    factsReads :: [RegisterFact],
    factsReadsMemory :: Bool,
    factsWrites :: [RegisterFact],
    factsWritesMemory :: Bool,
    factsMemoryAddress :: Word32,
    -- | 0 when it touched no memory
    factsMemoryWidth :: Int,
    factsMemoryBase :: Int,
    factsMemoryOffset :: Int32,
    factsMemoryBefore :: Int32,
    factsMemoryAfter :: Int32,
    factsHighChanged :: Bool,
    factsLowChanged :: Bool,
    -- | the registers when its source line began
    factsLineRegisters :: UArray Int Int32,
    -- | control did not fall through
    factsTransfers :: Bool,
    factsInDelaySlot :: Bool,
    factsIsSyscall :: Bool,
    factsSyscallNumber :: Int32,
    factsRaisedException :: Bool,
    factsExceptionCode :: Int,
    -- | the C renderings and outcomes; "" when there is none
    factsRealC :: String,
    factsSourceC :: String,
    factsRealOutcome :: String,
    factsLineOutcome :: String
  }

-- | The teaching mode's state: the choices the flags made, the scanned
-- files, the snapshot, and what the session has shown.
data Teaching = Teaching
  { -- | 0 off, 1 to 4 the levels (C: @explain_level@)
    teachingLevel :: Int,
    teachingEncoding :: ExplainEncoding,
    teachingPractice :: ExplainPractice,
    -- | @-explain-only@'s routines, in order
    teachingOnly :: [String],
    -- explain-source.c

    -- | the scanned files, from 1
    teachingFiles :: Map Int SourceFile,
    -- | files registered now are startup files
    teachingRegisteringStartup :: Bool,
    -- explain.c

    teachingSnapshot :: Snapshot,
    -- | the commands the last step offered to tab completion
    teachingSuggestions :: [String],
    -- explain-views.c

    teachingLastStep :: Maybe StepFacts,
    teachingLastDepth :: ViewDepth,
    -- | the registers when the current source line began
    teachingLineStartRegisters :: UArray Int Int32,
    -- | how many times each instruction has run; a loop's top with its
    -- low bit set counts the loop's passes
    teachingRunCounts :: Map Word32 Int,
    -- | the steps not narrated since the last narrated one
    teachingSkippedCount :: Int,
    teachingSkippedStartup :: Bool,
    teachingSkippedKernel :: Bool,
    teachingSkippedRoutine :: Maybe Kept,
    teachingUserCodeHasRun :: Bool,
    -- | what the C view printed last
    teachingShownFile :: Int,
    teachingShownHeadingLine :: Int,
    teachingShownStatementLine :: Int,
    teachingShownRoutine :: Maybe Kept,
    teachingPassAnnounced :: Bool,
    teachingPreambleShown :: Set ViewDepth,
    -- | @watch@: a register, or -1
    teachingWatchRegister :: Int,
    -- | @watch@: a C variable, or ""
    teachingWatchVariable :: String,
    -- | the glossary terms explained, by their place in the glossary
    teachingTermsSeen :: Set Int,
    -- | the field names explained, by their place in the list of them
    teachingFieldsSeen :: Set Int,
    -- | the stack pictures drawn
    teachingPicturesShown :: Set StackPicture,
    -- | the categories and letter modifiers explained
    teachingNamesSeen :: [String]
  }

-- | The state before any flag or step.
--
-- >>> teachingLevel initialTeaching
-- 0
-- >>> teachingShownHeadingLine initialTeaching
-- -1
initialTeaching :: Teaching
initialTeaching =
  Teaching
    { teachingLevel = 0,
      teachingEncoding = EncodingByLevel,
      teachingPractice = PracticeOff,
      teachingOnly = [],
      teachingFiles = Map.empty,
      teachingRegisteringStartup = False,
      teachingSnapshot = emptySnapshot,
      teachingSuggestions = [],
      teachingLastStep = Nothing,
      teachingLastDepth = DepthC,
      teachingLineStartRegisters = listArray (0, 31) (replicate 32 0),
      teachingRunCounts = Map.empty,
      teachingSkippedCount = 0,
      teachingSkippedStartup = False,
      teachingSkippedKernel = False,
      teachingSkippedRoutine = Nothing,
      teachingUserCodeHasRun = False,
      teachingShownFile = 0,
      teachingShownHeadingLine = -1,
      teachingShownStatementLine = -1,
      teachingShownRoutine = Nothing,
      teachingPassAnnounced = False,
      teachingPreambleShown = Set.empty,
      teachingWatchRegister = -1,
      teachingWatchVariable = "",
      teachingTermsSeen = Set.empty,
      teachingFieldsSeen = Set.empty,
      teachingPicturesShown = Set.empty,
      teachingNamesSeen = []
    }
