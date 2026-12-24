{-# LANGUAGE RecordWildCards #-}

-- | The teaching mode: a step's facts, and the views that render them
-- (C: src/explain-views.c).
--
-- 'explainAfter' gathers what one instruction did into a 'StepFacts' (what
-- it read and wrote, its C rendering, its outcome in the student's terms),
-- then prints it in the view that is on:
--
-- * level 1, the C view: instructions grouped under the source's
--   statement comments, one line each;
-- * level 2, the instruction view: an outcome line, then fixed sections;
-- * level 3, the machine view: level 2 plus the machine's rules;
-- * the encoding views: the field box or the decode frames, after a step;
-- * the practice view: a debugger's display, in place of the narration.
--
-- The views say a thing once: a term is explained the first time it
-- appears, a repeated instruction prints its outcome line only, and
-- startup code is summarized in one line.  Text is bytes, one 'Char' each;
-- the wrapping counts bytes, as the C engine's does.
module ExplainViews
  ( explainAfter,
    explainProgramExit,
    explainSetLevel,
    explainWatch,
    explainMore,
    explainOnly,
    wrapText,
  )
where

import Control.Monad (forM_, unless, when)
import Data.Array.IO (getElems)
import Data.Array.Unboxed (UArray, listArray, (!))
import Data.Bits ((.&.), (.|.))
import Data.Char (chr)
import Data.Int (Int16, Int32)
import Data.List (isInfixOf, isPrefixOf, nub)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust)
import Data.Set qualified as Set
import Data.Word (Word16, Word32)
import Explain
import ExplainC
import ExplainSource
import ExplainTypes
import Instruction (instructionEncodeIO)
import Memory
import OpcodeTables (NameValueValue (..), lookupByValue, nameTable, opcodeOfToken, opcodeTokenName, opcodeTypeOfToken)
import OpcodeTypes (OpType (..))
import Opcodes
import Output (writeError)
import Registers (exceptionCode, getGeneralPurposeRegister, registerNames)
import State
import Text.Printf (printf)
import Types

-- ------------ output helpers ------------

-- | Write narration, cut at 1023 bytes as the C engine's buffer is
-- (C: @say@).
say :: String -> IO ()
say text = writeError (take 1023 text)

-- | The lines of a text wrapped to 80 columns: the first prefix before its
-- first line, the second before the others.  A newline in the text is a
-- space; a word longer than a line is cut (C: @say_wrapped@).
--
-- >>> wrapText "  > " "    " "one two\nthree"
-- ["  > one two three\n"]
-- >>> length (wrapText "" "" (unwords (replicate 30 "word")))
-- 2
wrapText :: String -> String -> String -> [String]
wrapText first rest = go first
  where
    width :: Int
    width = 80 - length first
    separator :: Char -> Bool
    separator c = c == ' ' || c == '\n'
    go :: String -> String -> [String]
    go prefix text = case dropWhile separator text of
      [] -> []
      at -> case takeLine "" at of
        (line, remaining) -> (prefix ++ line ++ "\n") : go rest remaining
    takeLine :: String -> String -> (String, String)
    takeLine line at = case at of
      [] -> (line, [])
      _ ->
        let word :: String
            word = takeWhile (not . separator) at
            needed :: Int
            needed = if null line then length word else length line + 1 + length word
            spaced :: String
            spaced = if null line then line else line ++ " "
         in if needed > width && not (null line)
              then (line, at)
              else takeLine (spaced ++ take (80 - length spaced) word) (dropWhile separator (drop (length word) at))

-- | Print a text wrapped to 80 columns.
sayWrapped :: String -> String -> String -> IO ()
sayWrapped first rest text = mapM_ say (wrapText first rest text)

-- | One labelled section of the instruction view (C: @say_section@).
saySection :: String -> String -> IO ()
saySection label = sayWrapped (take 31 (printf "     %-9s " label)) "               "

-- | The tops of the segments, for telling an address from a number.
data Tops = Tops
  { topsText :: Word32,
    topsData :: Word32,
    topsStackBottom :: Word32,
    topsKernelText :: Word32,
    topsKernelData :: Word32
  }

-- | Read the segments' tops.
readTops :: Spim -> IO Tops
readTops s = do
  topsText :: Word32 <- get (textTop s)
  topsData :: Word32 <- get (dataTop s)
  topsStackBottom :: Word32 <- get (stackBottom s)
  topsKernelText :: Word32 <- get (kernelTextTop s)
  topsKernelData :: Word32 <- get (kernelDataTop s)
  pure Tops {..}

-- | A value as the view at a depth shows it: an address in hex (or, in the
-- C view, by the words "an address"), a number in decimal, with its hex
-- beside it when asked for (C: @value_text@).
--
-- >>> let tops = Tops 0x400010 0x10001000 0x7fff0000 0x80000200 0x90000100
-- >>> map (\v -> valueText tops v DepthMachine True) [5, 0x400004, -100000]
-- ["5 (0x00000005)","0x00400004","0xfffe7960"]
-- >>> valueText tops 0x400004 DepthC False
-- "an address"
valueText :: Tops -> Int32 -> ViewDepth -> Bool -> String
valueText tops value depth withHex
  | looksLikeAddress = if depth == DepthC then "an address" else hex
  | value < -32768 || value > 65535 = hex
  | withHex && depth >= DepthMachine = printf "%d (0x%08x)" value address
  | otherwise = show value
  where
    address :: Word32
    address = fromIntegral value
    hex :: String
    hex = printf "0x%08x" address
    looksLikeAddress :: Bool
    looksLikeAddress =
      (address >= textBottom && address <= topsText tops)
        || (address >= dataBottom && address <= topsData tops)
        || (address >= topsStackBottom tops && address <= stackTop)
        || (address >= kernelTextBottom && address <= topsKernelText tops)
        || (address >= kernelDataBottom && address <= topsKernelData tops)

-- | The value of an integer register now.
liveRegister :: Spim -> Int -> IO Int32
liveRegister s n = (!! n) <$> getElems (generalPurposeRegisters s)

-- | The integer registers now.
liveRegisters :: Spim -> IO (UArray Int Int32)
liveRegisters s = listArray (0, 31) <$> getElems (generalPurposeRegisters s)

-- ------------ where an instruction came from ------------

-- | The file and line of the instruction at an address; Nothing when
-- there is no instruction there or it has no source line (C: @locate@).
locate :: Spim -> Word32 -> IO (Maybe (Int, Int))
locate s address = do
  found :: Maybe (Maybe InstructionRef) <- memoryPeekInstruction s address
  case found of
    Just (Just ref) -> do
      i :: Instruction <- get ref
      let line :: Int
          line = sourceLineNumberOf i
      pure (if line /= 0 then Just (instructionSourceFile i, line) else Nothing)
    _ -> pure Nothing

-- | The line of its source file an instruction came from, or 0
-- (C: @source_line_number@).
sourceLineNumberOf :: Instruction -> Int
sourceLineNumberOf i = if instructionSourceFile i /= 0 then instructionSourceLineNumber i else 0

-- | The scanned source files.
filesOf :: Spim -> IO Files
filesOf s = teachingFiles <$> get (teaching s)

-- | A name for an address in an instruction's operand: the label defined
-- there, else the address in hex (C: @address_name@).
addressName :: Spim -> Word32 -> IO String
addressName s address = do
  place :: Maybe (Int, Int) <- locate s address
  files :: Files <- filesOf s
  let label :: Maybe Kept
      label = place >>= uncurry (sourceLabel files)
  pure (take 63 (maybe (printf "0x%08x" address) keptText label))

-- | "line N", or what else to call the instruction at an address
-- (C: @place_name@).
placeName :: Spim -> Word32 -> IO String
placeName s address = do
  files :: Files <- filesOf s
  found :: Maybe (Maybe InstructionRef) <- memoryPeekInstruction s address
  startupInstruction :: Bool <- case found of
    Just (Just ref) -> do
      i :: Instruction <- get ref
      pure (instructionSourceFile i /= 0 && sourceIsStartup files (instructionSourceFile i))
    _ -> pure False
  place :: Maybe (Int, Int) <- locate s address
  pure $ case place of
    _ | startupInstruction -> "the startup code"
    Nothing -> printf "0x%08x" address
    Just (file, line)
      | sourceIsStartup files file -> "the startup code"
      | otherwise -> printf "line %d" line

-- | Count one more run of the instruction at an address, giving the new
-- count (C: @count_run@).
countRun :: Spim -> Word32 -> IO Int
countRun s address = do
  t :: Teaching <- get (teaching s)
  let count :: Int
      count = Map.findWithDefault 0 address (teachingRunCounts t) + 1
  set (teaching s) t {teachingRunCounts = Map.insert address count (teachingRunCounts t)}
  pure count

-- ------------ the real instruction as a statement ------------

-- | A register operand (C: @set_register@).
registerOperand :: Int -> Operand
registerOperand n = Operand {operandKind = OperandRegister, operandText = '$' : registerName n, operandRegister = n, operandNumber = 0, operandLabel = ""}

-- | A number operand (C: @set_number@).
numberOperand :: Int32 -> Operand
numberOperand n = Operand {operandKind = OperandNumber, operandText = show n, operandRegister = -1, operandNumber = n, operandLabel = ""}

-- | A label operand naming an address (C: @set_label@).
labelOperand :: String -> Operand
labelOperand text = Operand {operandKind = OperandLabel, operandText = text, operandRegister = -1, operandNumber = 0, operandLabel = ""}

-- | The real instruction rebuilt from its fields, whether its operand
-- shape could be, the registers it reads in operand order, and its text
-- (C: @describe_real@).
describeReal :: Spim -> Instruction -> Snapshot -> IO (Statement, Bool, [Int], String)
describeReal s i before = case lookupByValue nameTable (instructionOpcode i) of
  Nothing -> pure (emptyStatement {statementMnemonic = "?"}, False, [], "")
  Just entry -> do
    delayed :: Bool <- get (optionDelayedBranches s)
    let opcode :: Maybe Opcode
        opcode = opcodeOfToken (instructionOpcode i)
        sourceRegister :: Int
        sourceRegister = instructionSourceRegister i
        targetRegister :: Int
        targetRegister = instructionTargetRegister i
        destinationRegister :: Int
        destinationRegister = instructionDestinationRegister i
        zeroExtends :: Bool
        zeroExtends = opcode `elem` map Just [TOKEN_ANDI_OPCODE, TOKEN_ORI_OPCODE, TOKEN_XORI_OPCODE, TOKEN_LUI_OPCODE]
        immediate :: Int32
        immediate =
          if zeroExtends
            then fromIntegral (fromIntegral (instructionImmediate i) :: Word16)
            else fromIntegral (instructionImmediate i)
        branchTarget :: Word32
        branchTarget = snapshotProgramCounter before + fromIntegral (branchOffset i) + (if delayed then 4 else 0)
        offset :: Int16
        offset = instructionImmediate i
        mnemonic :: String
        mnemonic = take 15 (nvvName entry)
    (operands, readRegisters, known) :: ([Operand], [Int], Bool) <- case nvvValue2 entry of
      DESTINATION_REGISTER_SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION ->
        pure (map registerOperand [destinationRegister, sourceRegister, targetRegister], [sourceRegister, targetRegister], True)
      DESTINATION_REGISTER_TARGET_REGISTER_SOURCE_REGISTER_INSTRUCTION ->
        pure (map registerOperand [destinationRegister, targetRegister, sourceRegister], [targetRegister, sourceRegister], True)
      DESTINATION_REGISTER_TARGET_REGISTER_SHIFT_AMOUNT_INSTRUCTION ->
        pure ([registerOperand destinationRegister, registerOperand targetRegister, numberOperand (fromIntegral (instructionShiftAmount i))], [targetRegister], True)
      TARGET_REGISTER_SOURCE_REGISTER_IMMEDIATE_INSTRUCTION ->
        pure ([registerOperand targetRegister, registerOperand sourceRegister, numberOperand immediate], [sourceRegister], True)
      TARGET_REGISTER_IMMEDIATE_INSTRUCTION ->
        pure ([registerOperand targetRegister, (numberOperand immediate) {operandText = printf "0x%x" (fromIntegral immediate :: Word32)}], [], True)
      TARGET_REGISTER_ADDRESS_INSTRUCTION ->
        let memory :: Operand
            memory =
              Operand
                { operandKind = OperandMemory,
                  operandText = take 63 (printf "%d($%s)" offset (registerName sourceRegister)),
                  operandRegister = sourceRegister,
                  operandNumber = fromIntegral offset,
                  operandLabel = ""
                }
         in pure ([registerOperand targetRegister, memory], [sourceRegister], True)
      SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION ->
        pure (map registerOperand [sourceRegister, targetRegister], [sourceRegister, targetRegister], True)
      DESTINATION_REGISTER_INSTRUCTION -> pure ([registerOperand destinationRegister], [], True)
      SOURCE_REGISTER_INSTRUCTION -> pure ([registerOperand sourceRegister], [sourceRegister], True)
      DESTINATION_REGISTER_SOURCE_REGISTER_INSTRUCTION ->
        pure (map registerOperand [destinationRegister, sourceRegister], [sourceRegister], True)
      BRANCH_SOURCE_REGISTER_LABEL_INSTRUCTION -> do
        name :: String <- addressName s branchTarget
        pure ([registerOperand sourceRegister, labelOperand name], [sourceRegister], True)
      BRANCH_SOURCE_REGISTER_TARGET_REGISTER_LABEL_INSTRUCTION -> do
        name :: String <- addressName s branchTarget
        pure ([registerOperand sourceRegister, registerOperand targetRegister, labelOperand name], [sourceRegister, targetRegister], True)
      J_TYPE_INSTRUCTION -> do
        name :: String <- addressName s ((snapshotProgramCounter before .&. 0xf0000000) .|. (instructionTarget i * 4))
        pure ([labelOperand name], [], True)
      NO_ARGUMENT_TYPE_INSTRUCTION -> pure ([], [], True)
      _ -> pure ([], [], False)
    let stores :: Bool
        stores = opcode `elem` map Just [TOKEN_SW_OPCODE, TOKEN_SH_OPCODE, TOKEN_SB_OPCODE]
        -- A store reads the register it stores, as the second read.
        readSlots :: [Int]
        readSlots = case (stores, readRegisters ++ repeat (-1)) of
          (True, first : _) -> [first, targetRegister, -1]
          (_, padded) -> take 3 padded
        listed :: [Int]
        listed = nub (filter (> 0) readSlots)
        real :: Statement
        real = Statement {statementMnemonic = mnemonic, statementOperands = operands}
        text :: String
        text = take 159 (mnemonic ++ concat (zipWith (++) (" " : repeat ", ") (map operandText operands)))
    pure (real, known, listed, text)

-- | The register an instruction of this operand shape writes even when the
-- value it writes equals the old one; -1 when it has none
-- (C: @nominal_destination@).
nominalDestination :: Bool -> Statement -> Instruction -> Int
nominalDestination hasReal real i
  | not hasReal || statementCount real == 0 || operandKind (operandAt real 0) /= OperandRegister = -1
  | otherwise = case statementKind real of
      StatementPlain
        | writesHighLow || statementMnemonic real == "nop" -> -1
        | otherwise -> operandRegister (operandAt real 0)
      _ -> -1
  where
    writesHighLow :: Bool
    writesHighLow =
      opcodeOfToken (instructionOpcode i)
        `elem` map Just [TOKEN_MULT_OPCODE, TOKEN_MULTU_OPCODE, TOKEN_DIV_OPCODE, TOKEN_DIVU_OPCODE, TOKEN_MTHI_OPCODE, TOKEN_MTLO_OPCODE]

-- ------------ outcomes ------------

-- | True when a statement names a register among its operands, from an
-- operand on (C: @statement_uses@).
statementUses :: Statement -> Int -> Int -> Bool
statementUses statement number from =
  any (\o -> (operandKind o == OperandRegister || operandKind o == OperandMemory) && operandRegister o == number) (drop from (statementOperands statement))

-- | The memory operand of a load or store (C: @memory_operand@).
memoryOperand :: Statement -> Maybe Operand
memoryOperand statement
  | statementCount statement == 2 && operandKind second `elem` [OperandMemory, OperandLabel] = Just second
  | otherwise = Nothing
  where
    second :: Operand
    second = operandAt statement 1

-- | True for a byte C's @isprint@ accepts.
isPrint :: Int -> Bool
isPrint byte = byte >= 0x20 && byte < 0x7f

-- | What a system call did, in a few words (C: @syscall_outcome@).
syscallOutcome :: Spim -> StepFacts -> Snapshot -> IO String
syscallOutcome s facts before = do
  result :: Int32 <- liveRegister s 2
  let argument :: Int32
      argument = snapshotRegisters before ! 4
      character :: Int
      character = fromIntegral (argument .&. 0xff)
  case factsSyscallNumber facts of
    1 -> pure (printf "printed \"%d\"" argument)
    4 -> do
      bytes :: [Int32] <- mapM (\n -> explainPeek s (fromIntegral argument + n) 1) [0 .. 31]
      let -- The C loop stops when fewer than 8 bytes of its 160 are left.
          bounded :: String
          bounded = limit 9 (zipWith piece [0 ..] (takeWhile (/= 0) bytes))
          piece :: Int -> Int32 -> String
          piece n byte = escape (fromIntegral byte) ++ (if n == 31 then "..." else "")
          limit :: Int -> [String] -> String
          limit used pieces = case pieces of
            next : more | used + 8 < 160 -> next ++ limit (used + length next) more
            _ -> []
      pure ("printed \"" ++ bounded ++ "\"")
    11
      | isPrint character -> pure (printf "printed '%c'" (chr character))
      | otherwise -> pure (printf "printed the character %d" character)
    5 -> pure (printf "read the number %d into v0" result)
    12 -> pure (printf "read a character into v0 (%d)" result)
    8 -> pure "read a line into the buffer a0 points to"
    10 -> pure "the program ended"
    17 -> pure "the program ended"
    number -> pure (printf "ran system call %d; v0 = %d" number result)
  where
    escape :: Int -> String
    escape byte
      | byte == 10 = "\\n"
      | byte == 9 = "\\t"
      | isPrint byte = [chr byte]
      | otherwise = printf "\\x%02x" byte

-- | A system call as a C call, with the names of the demos'
-- examples/src/io.h and os.h (C: @syscall_c@).
--
-- >>> map syscallC [1, 10, 17, 99]
-- ["print_int(a0);","os_exit(0);","os_exit(a0);",""]
syscallC :: Int32 -> String
syscallC number = case number of
  1 -> "print_int(a0);"
  4 -> "print_string(a0);"
  11 -> "print_char(a0);"
  5 -> "v0 = read_int();"
  12 -> "v0 = read_char();"
  8 -> "read_string(a0, a1);"
  10 -> "os_exit(0);"
  17 -> "os_exit(a0);"
  13 -> "v0 = open(a0, a1, a2);"
  14 -> "v0 = read(a0, a1, a2);"
  15 -> "v0 = write(a0, a1, a2);"
  16 -> "close(a0);"
  9 -> "v0 = sbrk(a0);"
  _ -> ""

-- | Append to an outcome (", "-separated) how a register changed, as the
-- view at a depth writes it (C: @append_register_change@).
appendRegisterChange :: Tops -> String -> Int -> Int32 -> Int32 -> Bool -> ViewDepth -> String
appendRegisterChange tops out number before after self depth
  | self && before /= after && oldText /= newText = out ++ printf "%s%s: %s -> %s" separator name oldText newText
  | otherwise = out ++ printf "%s%s = %s" separator name newText
  where
    oldText :: String
    oldText = valueText tops before depth False
    newText :: String
    newText = valueText tops after depth False
    separator :: String
    separator = if null out then "" else ", "
    name :: String
    name = registerNames !! number

-- | The names of the exceptions an outcome reports, by code.
exceptionName :: Int -> String
exceptionName code = case code of
  4 -> "an address error on a load"
  5 -> "an address error on a store"
  6 -> "a bad instruction address"
  7 -> "a bad data address"
  9 -> "a breakpoint"
  10 -> "a reserved instruction"
  12 -> "an arithmetic overflow"
  13 -> "a trap"
  _ -> "an exception"

-- | The outcome of a statement, one of the two a step has: the real
-- instruction's, given the registers before it, or its source line's,
-- given the registers when the line began.  Written for the view at a
-- depth (C: @describe_outcome@).
describeOutcome :: Spim -> StepFacts -> Statement -> UArray Int Int32 -> Snapshot -> ViewDepth -> IO String
describeOutcome s facts statement registers before depth = do
  next :: String <- take 47 <$> placeName s (factsNextProgramCounter facts)
  tops :: Tops <- readTops s
  live :: UArray Int Int32 <- liveRegisters s
  high :: Int32 <- get (registerMultiplyDivideHigh s)
  low :: Int32 <- get (registerMultiplyDivideLow s)
  files :: Files <- filesOf s
  let kind :: StatementKind
      kind = if factsIsSyscall facts then StatementSyscall else statementKind statement
      targetText :: String
      targetText = fromMaybe "(null)" (statementTarget statement)
  outcome :: String <- case kind of
    StatementBranch -> do
      let condition :: Maybe (String, Bool)
          condition = branchCondition (registers !) (depth /= DepthC) statement
          conditionText :: String
          conditionText = maybe "the condition" (take 159 . fst) condition
          holds :: Bool
          holds = maybe (factsTransfers facts) snd condition
      pure $
        if depth == DepthC
          then
            if holds
              then printf "%s is true: go to %s" conditionText targetText
              else printf "%s is false: go on" conditionText
          else
            if holds
              then printf "taken: %s is true, so %s runs next" conditionText next
              else printf "not taken: %s is false, so %s runs next" conditionText next
    StatementGoto -> pure (printf "go to %s (%s)" targetText next)
    StatementCall -> pure $ case statementTarget statement of
      Just target -> printf "call %s (%s)" target next
      Nothing -> printf "call the routine at %s" next
    StatementReturn ->
      pure (if operandRegister (operandAt statement 0) == 31 then printf "return to %s" next else printf "go to %s" next)
    StatementSyscall -> syscallOutcome s facts before
    _ -> do
      let destination :: Int
          destination
            | kind == StatementPlain && statementCount statement > 0 && operandKind (operandAt statement 0) == OperandRegister =
                operandRegister (operandAt statement 0)
            | otherwise = -1
          nominal :: Int
          nominal = nominalDestination (factsHasReal facts) (factsReal facts) (factsInstruction facts)
          addRegister :: String -> Int -> String
          addRegister acc n =
            let changed :: Bool
                changed = live ! n /= registers ! n
                named :: Bool
                named = statementUses statement n 0
                isDestination :: Bool
                isDestination = n == destination && not (null (factsWrites facts))
             in if (changed && (named || kind == StatementUnknown)) || (isDestination && nominal >= 0)
                  then appendRegisterChange tops acc n (registers ! n) (live ! n) (statementUses statement n 1) depth
                  else acc
          withRegisters :: String
          withRegisters = foldl addRegister "" [1 .. 31]
          place :: String
          place = case memoryOperand statement of
            Just memory -> take 159 (renderMemory (sourceVariable files (factsFile facts) (factsLine facts)) (statementMnemonic statement) memory)
            Nothing -> "memory"
          oldText :: String
          oldText = valueText tops (factsMemoryBefore facts) depth False
          newText :: String
          newText = valueText tops (factsMemoryAfter facts) depth False
          withMemory :: String
          withMemory
            | not (factsWritesMemory facts) = withRegisters
            | factsMemoryBefore facts /= factsMemoryAfter facts && oldText /= newText =
                withRegisters ++ printf "%s%s: %s -> %s" (commaAfter withRegisters) place oldText newText
            | otherwise = withRegisters ++ printf "%s%s = %s" (commaAfter withRegisters) place newText
          -- A multiply or divide is for its HI and LO, changed or not.
          setsHighLow :: Bool
          setsHighLow = statementCount statement == 2 && ("mult" `isPrefixOf` statementMnemonic statement || "div" `isPrefixOf` statementMnemonic statement)
          withHighLow :: String
          withHighLow
            | factsLowChanged facts || factsHighChanged facts || setsHighLow = withMemory ++ printf "%slo = %d, hi = %d" (commaAfter withMemory) low high
            | otherwise = withMemory
      pure $ case withHighLow of
        [] -> if kind == StatementUnknown then "(no register changed)" else "nothing changed"
        text -> text
  pure . take 159 $
    if factsRaisedException facts
      then printf "exception %d (%s): the instruction did not finish" (factsExceptionCode facts) (exceptionName (factsExceptionCode facts))
      else outcome
  where
    commaAfter :: String -> String
    commaAfter text = if null text then "" else ", "

-- ------------ gathering ------------

-- | What the instruction just run did (C: @gather@).
gather :: Spim -> Instruction -> IO StepFacts
gather s i = do
  before :: Snapshot <- saveSnapshot s
  nextProgramCounter :: Word32 <- get (registerProgramCounter s)
  let programCounter :: Word32
      programCounter = snapshotProgramCounter before
      file :: Int
      file = instructionSourceFile i
      line :: Int
      line = sourceLineNumberOf i
  executionCount :: Int <- countRun s programCounter
  raised :: Bool <- get (exceptionOccurred s)
  delayed :: Bool <- get (optionDelayedBranches s)
  inDelaySlot :: Bool <-
    if not delayed
      then pure False
      else do
        found :: Maybe (Maybe InstructionRef) <- memoryPeekInstruction s (programCounter - 4)
        case found of
          Just (Just ref) -> do
            previous :: Instruction <- get ref
            let opcode :: Maybe Opcode
                opcode = opcodeOfToken (instructionOpcode previous)
                shape :: Maybe OpType
                shape = opcodeTypeOfToken (instructionOpcode previous)
            pure
              ( opcode == Just TOKEN_JR_OPCODE
                  || opcode == Just TOKEN_JALR_OPCODE
                  || shape `elem` map Just [BRANCH_SOURCE_REGISTER_LABEL_INSTRUCTION, BRANCH_SOURCE_REGISTER_TARGET_REGISTER_LABEL_INSTRUCTION, J_TYPE_INSTRUCTION]
              )
          _ -> pure False
  code :: Int <- exceptionCode s
  -- The real instructions one source line became sit next to each other,
  -- so the instruction's place among them is counted from its neighbors.
  let sameLine :: Maybe (Int, Int) -> Bool
      sameLine place = place == Just (file, line)
      countAway :: (Word32 -> Word32) -> Word32 -> IO Int
      countAway move at = do
        place :: Maybe (Int, Int) <- locate s (move at)
        if sameLine place then (+ 1) <$> countAway move (move at) else pure 0
  above :: Int <- if line /= 0 then countAway (subtract 4) programCounter else pure 0
  below :: Int <- if line /= 0 then countAway (+ 4) programCounter else pure 0
  let part :: Int
      part = 1 + above
      partCount :: Int
      partCount = part + below
  when (part <= 1) $ modify (teaching s) (\t -> t {teachingLineStartRegisters = snapshotRegisters before})
  lineRegisters :: UArray Int Int32 <- teachingLineStartRegisters <$> get (teaching s)
  files :: Files <- filesOf s
  let parsed :: Maybe (Statement, String)
      parsed = sourceTextOf files file line >>= parseStatement . take 511
  (real, hasReal, registersRead, realText) :: (Statement, Bool, [Int], String) <- describeReal s i before
  let opcode :: Maybe Opcode
      opcode = opcodeOfToken (instructionOpcode i)
      width :: Int
      width = case opcode of
        Just TOKEN_LW_OPCODE -> 4
        Just TOKEN_LH_OPCODE -> 2
        Just TOKEN_LHU_OPCODE -> 2
        Just TOKEN_LB_OPCODE -> 1
        Just TOKEN_LBU_OPCODE -> 1
        Just TOKEN_SW_OPCODE -> 4
        Just TOKEN_SH_OPCODE -> 2
        Just TOKEN_SB_OPCODE -> 1
        _ -> 0
      isStore :: Bool
      isStore = opcode `elem` map Just [TOKEN_SW_OPCODE, TOKEN_SH_OPCODE, TOKEN_SB_OPCODE]
      base :: Int
      base = if width /= 0 then instructionBase i else 0
      offset :: Int32
      offset = if width /= 0 then fromIntegral (instructionImmediate i) else 0
      memoryAddress :: Word32
      memoryAddress = if width /= 0 then fromIntegral (snapshotRegisters before ! base + offset) else 0
  memoryAfter :: Int32 <- if width /= 0 then explainPeek s memoryAddress width else pure 0
  live :: UArray Int Int32 <- liveRegisters s
  high :: Int32 <- get (registerMultiplyDivideHigh s)
  low :: Int32 <- get (registerMultiplyDivideLow s)
  let destination :: Int
      destination = nominalDestination hasReal real i
      writes :: [RegisterFact]
      writes =
        [ RegisterFact {registerFactNumber = n, registerFactBefore = snapshotRegisters before ! n, registerFactAfter = live ! n}
        | n <- [1 .. 31],
          live ! n /= snapshotRegisters before ! n || (n == destination && not raised)
        ]
      isSyscall :: Bool
      isSyscall = opcode == Just TOKEN_SYSCALL_OPCODE
      syscallNumber :: Int32
      syscallNumber = snapshotRegisters before ! 2
      variableOf :: String -> Maybe String
      variableOf = sourceVariable files file line
      realC :: String
      realC
        | isSyscall = syscallC syscallNumber
        | hasReal = fromMaybe "" (renderC variableOf real)
        | otherwise = ""
      sourceC :: String
      sourceC
        | isSyscall = realC
        | otherwise = maybe "" (fromMaybe "" . renderC variableOf . fst) parsed
  pure
    StepFacts
      { factsInstruction = i,
        factsProgramCounter = programCounter,
        factsNextProgramCounter = nextProgramCounter,
        factsExecutionCount = executionCount,
        factsFile = file,
        factsLine = line,
        factsHasSource = isJust parsed,
        factsSourceText = maybe "" snd parsed,
        factsSource = maybe emptyStatement fst parsed,
        factsEndsLine = part == partCount,
        factsPart = part,
        factsPartCount = partCount,
        factsFromPseudo = isJust (instructionExpansionOf i) && instructionExpansionOfPseudo i,
        factsRealText = realText,
        factsReal = real,
        factsHasReal = hasReal,
        factsReads = [RegisterFact {registerFactNumber = n, registerFactBefore = snapshotRegisters before ! n, registerFactAfter = snapshotRegisters before ! n} | n <- registersRead],
        factsReadsMemory = width /= 0 && not isStore,
        factsWrites = writes,
        factsWritesMemory = width /= 0 && isStore && not raised,
        factsMemoryAddress = memoryAddress,
        factsMemoryWidth = width,
        factsMemoryBase = base,
        factsMemoryOffset = offset,
        factsMemoryBefore = if isStore then snapshotMemoryValue before else memoryAfter,
        factsMemoryAfter = memoryAfter,
        factsHighChanged = high /= snapshotHigh before,
        factsLowChanged = low /= snapshotLow before,
        factsLineRegisters = lineRegisters,
        factsTransfers = nextProgramCounter /= programCounter + 4,
        factsInDelaySlot = inDelaySlot,
        factsIsSyscall = isSyscall,
        factsSyscallNumber = syscallNumber,
        factsRaisedException = raised,
        factsExceptionCode = code,
        factsRealC = realC,
        factsSourceC = sourceC,
        factsRealOutcome = "",
        factsLineOutcome = ""
      }

-- | Fill a step's two outcomes for the view at a depth.  A line the
-- narration cannot read as C takes the real instruction's outcome
-- (C: @describe_outcomes@).
describeOutcomes :: Spim -> StepFacts -> ViewDepth -> IO StepFacts
describeOutcomes s facts depth = do
  before :: Snapshot <- saveSnapshot s
  realOutcome :: String <- describeOutcome s facts (factsReal facts) (snapshotRegisters before) before depth
  lineOutcome :: String <-
    if factsHasSource facts && (factsIsSyscall facts || statementKind (factsSource facts) /= StatementUnknown)
      then describeOutcome s facts (factsSource facts) (factsLineRegisters facts) before depth
      else pure realOutcome
  pure facts {factsRealOutcome = realOutcome, factsLineOutcome = lineOutcome}

-- ------------ what is narrated ------------

-- | The routine a step's instruction belongs to (C: @routine_of@).
routineOf :: Files -> StepFacts -> Maybe Kept
routineOf files facts = if factsLine facts /= 0 then sourceRoutine files (factsFile facts) (factsLine facts) else Nothing

-- | True when the step touches what @watch@ names, or nothing is watched
-- (C: @touches_watch@).
touchesWatch :: Teaching -> StepFacts -> Bool
touchesWatch t facts
  | teachingWatchRegister t /= -1 =
      any ((== teachingWatchRegister t) . registerFactNumber) (factsReads facts ++ factsWrites facts)
  | not (null (teachingWatchVariable t)) =
      factsMemoryWidth facts /= 0 && name == Just (teachingWatchVariable t)
  | otherwise = True
  where
    files :: Files
    files = teachingFiles t
    variableOf :: String -> Maybe String
    variableOf = sourceVariable files (factsFile facts) (factsLine facts)
    fromReal :: Maybe String
    fromReal = if factsHasReal facts then variableOf (operandText (operandAt (factsReal facts) 1)) else Nothing
    memory :: Maybe Operand
    memory = if factsHasSource facts then memoryOperand (factsSource facts) else Nothing
    name :: Maybe String
    name = case (fromReal, memory) of
      (Nothing, Just operand) -> case variableOf (operandText operand) of
        Nothing | operandKind operand == OperandLabel -> Just (operandText operand)
        found -> found
      _ -> fromReal

-- | True when the step is narrated in full (C: @is_narrated@).
isNarrated :: Teaching -> StepFacts -> Bool
isNarrated t facts
  | not (touchesWatch t facts) = False
  | null (teachingOnly t) = not (sourceIsStartup (teachingFiles t) (factsFile facts))
  | otherwise = maybe False ((`elem` teachingOnly t) . keptText) (routineOf (teachingFiles t) facts)

-- | True when a step not narrated is another kind of code than the run of
-- skipped steps before it (C: @ends_skipped_run@).
endsSkippedRun :: Teaching -> StepFacts -> Bool
endsSkippedRun t facts =
  teachingSkippedCount t > 0
    && ( sourceIsStartup (teachingFiles t) (factsFile facts) /= teachingSkippedStartup t
           || (factsProgramCounter facts >= kernelTextBottom) /= teachingSkippedKernel t
           || routineOf (teachingFiles t) facts /= teachingSkippedRoutine t
       )

-- | Count a step that is not narrated (C: @note_skipped@).
noteSkipped :: Spim -> StepFacts -> IO ()
noteSkipped s facts = modify (teaching s) $ \t ->
  let first :: Teaching
      first =
        if teachingSkippedCount t == 0
          then
            t
              { teachingSkippedStartup = sourceIsStartup (teachingFiles t) (factsFile facts),
                teachingSkippedKernel = factsProgramCounter facts >= kernelTextBottom,
                teachingSkippedRoutine = routineOf (teachingFiles t) facts
              }
          else t
      counted :: Teaching
      counted = first {teachingSkippedCount = teachingSkippedCount first + 1}
   in if not (teachingSkippedStartup counted) && not (teachingSkippedKernel counted)
        then counted {teachingUserCodeHasRun = True}
        else counted

-- | Say in one line what ran without narration; the flag says the program
-- is ending (C: @flush_skipped@).
flushSkipped :: Spim -> Bool -> IO ()
flushSkipped s atExit = do
  t :: Teaching <- get (teaching s)
  let count :: Int
      count = teachingSkippedCount t
      plural :: String
      plural = if count == 1 then "" else "s"
  unless (count == 0) $ do
    say $ case teachingSkippedRoutine t of
      _ | teachingSkippedKernel t -> printf "[the exception handler ran %d instruction%s]\n" count plural
      _
        | teachingSkippedStartup t && not (teachingUserCodeHasRun t) ->
            printf "[startup code: %d instruction%s set up argc and argv, then called main]\n" count plural
      _
        | teachingSkippedStartup t && atExit ->
            printf "[exit code: %d instruction%s passed main's return value to the exit system call]\n" count plural
      Just routine -> printf "[%s ran %d instruction%s, not narrated]\n" (keptText routine) count plural
      Nothing -> printf "[%d instruction%s ran, not narrated]\n" count plural
    modify (teaching s) (\t' -> t' {teachingSkippedCount = 0, teachingShownHeadingLine = -1})

-- ------------ the glossary ------------

-- | The terms the narration explains the first time each appears: the
-- lowest level that may use it, its name and its text (C: @glossary@).
glossary :: [(Int, String, String)]
glossary =
  [ (2, "PC", "the program counter, the address of the instruction that runs next. Addresses are written in hex (0x...)."),
    (2, "$zero", "a register that always holds 0; writing to it changes nothing."),
    (2, "$at", "the assembler's scratch register. It appears in the instructions the assembler writes for you; you never write to it."),
    (2, "$v0", "holds a function's return value, and the number of the system call a `syscall` asks for."),
    (2, "$a0", "$a0 to $a3 carry the arguments of a function call or a system call."),
    (2, "$ra", "the return address: `jal` puts the address of the instruction after the call here, and `jr $ra` goes back to it."),
    (2, "$sp", "the stack pointer: the address of the lowest word of the stack, which is the newest one. The stack grows downward, toward lower addresses: a function makes room for its variables by subtracting from $sp, and gives the room back by adding."),
    (2, "$fp", "the frame pointer: a fixed address inside the current function's part of the stack, which its variables are found from (-8($fp) is the word 8 bytes below it)."),
    (2, "pseudo-instruction", "shorthand the assembler accepts and rewrites as one or more real instructions; \"2 of 2\" is the second real instruction the line became."),
    (2, "expanded instruction", "an operand that does not fit in one instruction (a label's address, a large constant) makes the assembler write more than one."),
    (2, "label", "a name for an address: a place in the program to go to, or a piece of data."),
    (2, "N($reg)", "base + offset addressing: the memory at the address in the register plus N bytes."),
    (2, "int32_t", "a C integer 32 bits wide, as a register is; it is the type that C calls `int` here. uint32_t is the same without a sign, and int16_t and int8_t are 2 bytes and 1 byte wide."),
    (2, "syscall", "asks the operating system for a service (print, read, exit); $v0 says which one."),
    (2, "HI and LO", "two registers that multiply and divide write: the product (or quotient) in LO, its upper half (or the remainder) in HI. `mflo` and `mfhi` copy them out."),
    (3, "sign extension", "a 16-bit immediate or an 8- or 16-bit load is widened to 32 bits by copying its top bit, so a negative number stays negative; zero extension fills with 0 instead."),
    (3, "overflow trap", "add, addi and sub raise an exception when the signed result does not fit in 32 bits; the `u` forms wrap around instead."),
    (3, "alignment", "a word's address must be a multiple of 4 and a half's a multiple of 2, or the load or store raises an address error."),
    (3, "delay slot", "with -delayed_branches the instruction after a branch or jump runs before control transfers."),
    (3, "$rd, $rs, $rt", "how the description of a pseudo-instruction names its operands, whichever registers you wrote: $rd is the register it writes, $rs and $rt are the ones it reads. `imm` is a constant."),
    (3, "COD", utf8 "the textbook \"Computer Organization and Design\" by Patterson and Hennessy; \"COD §2.8\" is its section 2.8.")
  ]

-- | Mark a category's or modifier's name seen, at most 32; True when it
-- was seen before (C: @name_was_seen@).
nameWasSeen :: Spim -> String -> IO Bool
nameWasSeen s name = do
  t :: Teaching <- get (teaching s)
  let seen :: Bool
      seen = name `elem` teachingNamesSeen t
  unless (seen || length (teachingNamesSeen t) >= 32) $
    set (teaching s) t {teachingNamesSeen = teachingNamesSeen t ++ [name]}
  pure seen

-- | Print the @new here@ lines for the terms a step uses that the session
-- has not explained (or all of them, when forced), up to a level
-- (C: @say_new_terms@).
sayNewTerms :: Spim -> StepFacts -> Int -> Bool -> IO ()
sayNewTerms s facts level force = do
  delayed :: Bool <- get (optionDelayedBranches s)
  let opcode :: Maybe Opcode
      opcode = opcodeOfToken (instructionOpcode (factsInstruction facts))
      isOpcode :: [Opcode] -> Bool
      isOpcode = elem opcode . map Just
      registersNamed :: [Int]
      registersNamed =
        if factsHasReal facts
          then [operandRegister o | o <- statementOperands (factsReal facts), operandKind o `elem` [OperandRegister, OperandMemory]]
          else []
      kind :: StatementKind
      kind = if factsHasReal facts then statementKind (factsReal facts) else StatementUnknown
      uses :: [Bool]
      uses =
        [ True,
          0 `elem` registersNamed,
          1 `elem` registersNamed,
          2 `elem` registersNamed || factsIsSyscall facts,
          4 `elem` registersNamed,
          31 `elem` registersNamed || isOpcode [TOKEN_JAL_OPCODE],
          29 `elem` registersNamed,
          30 `elem` registersNamed,
          factsFromPseudo facts,
          factsPartCount facts > 1 && not (factsFromPseudo facts),
          kind `elem` [StatementBranch, StatementGoto, StatementCall],
          factsHasReal facts && any ((== OperandMemory) . operandKind) (statementOperands (factsReal facts)),
          any (`isInfixOf` factsRealC facts) ["int32_t", "int16_t", "int8_t"],
          factsIsSyscall facts,
          factsHighChanged facts || factsLowChanged facts || isOpcode [TOKEN_MFHI_OPCODE, TOKEN_MFLO_OPCODE],
          isOpcode [TOKEN_ADDI_OPCODE, TOKEN_ADDIU_OPCODE, TOKEN_SLTI_OPCODE, TOKEN_SLTIU_OPCODE, TOKEN_LB_OPCODE, TOKEN_LH_OPCODE, TOKEN_LBU_OPCODE, TOKEN_LHU_OPCODE],
          isOpcode [TOKEN_ADD_OPCODE, TOKEN_ADDI_OPCODE, TOKEN_SUB_OPCODE, TOKEN_ADDU_OPCODE, TOKEN_ADDIU_OPCODE, TOKEN_SUBU_OPCODE],
          factsMemoryWidth facts > 1,
          delayed && kind `elem` [StatementBranch, StatementGoto, StatementCall, StatementReturn],
          factsFromPseudo facts && factsPart facts == 1,
          maybe False (isInfixOf "(COD" . snd) (instructionCategory (factsInstruction facts))
        ]
      sayTerm :: String -> (Int, Bool, (Int, String, String)) -> IO String
      sayTerm label (term, used, (termLevel, name, text)) = do
        t :: Teaching <- get (teaching s)
        if used && termLevel <= level && (force || not (Set.member term (teachingTermsSeen t)))
          then do
            saySection label (take 511 (name ++ ": " ++ text))
            set (teaching s) t {teachingTermsSeen = Set.insert term (teachingTermsSeen t)}
            pure ""
          else pure label
  afterTerms :: String <- foldlM' sayTerm "new here" (zip3 [0 ..] uses glossary)
  afterCategory :: String <- case instructionCategory (factsInstruction facts) of
    Just (category, description) -> do
      seen :: Bool <- nameWasSeen s category
      if not seen || force
        then do
          let full :: String
              full = take 511 (category ++ " instructions: " ++ description)
          saySection afterTerms (if level < 3 then cutAt " (COD" full else full)
          pure ""
        else pure afterTerms
    Nothing -> pure afterTerms
  when (level >= 3) $ do
    let sayModifier :: String -> (String, String) -> IO String
        sayModifier label (letters, description) = do
          seen :: Bool <- nameWasSeen s letters
          if not seen || force
            then do
              saySection label (take 511 (printf "%s in `%s`: %s" letters (statementMnemonic (factsReal facts)) description))
              pure ""
            else pure label
    _ <- foldlM' sayModifier afterCategory (instructionModifiers (factsInstruction facts))
    pure ()
  where
    cutAt :: String -> String -> String
    cutAt mark text = case text of
      [] -> []
      c : more
        | mark `isPrefixOf` text -> []
        | otherwise -> c : cutAt mark more

-- | A left fold in IO.
foldlM' :: (b -> a -> IO b) -> b -> [a] -> IO b
foldlM' step acc items = case items of
  [] -> pure acc
  item : more -> step acc item >>= \acc' -> foldlM' step acc' more

-- ------------ the instruction and machine views ------------

-- | The introduction to a view, once per session (C: @say_preamble@).
sayPreamble :: Spim -> ViewDepth -> IO ()
sayPreamble s depth = do
  t :: Teaching <- get (teaching s)
  unless (Set.member depth (teachingPreambleShown t)) $ do
    set (teaching s) t {teachingPreambleShown = Set.insert depth (teachingPreambleShown t)}
    case depth of
      DepthC ->
        sayWrapped
          ""
          ""
          "Teaching mode, level 1. Each group is one statement of the C program (the comment that heads it in the assembly file), then the instructions that carry it out: the line number, the instruction as written, the same thing in C, and what changed. A C statement that takes several instructions is shown, indented, above them. A register ($t0, $a0, ...) is a variable the machine provides; the C drops its `$`. `int32_t` is C's `int` with its size, 32 bits, in the name."
      DepthInstruction -> instructionPreamble
      DepthMachine -> instructionPreamble
      _ -> pure ()
    say "\n"
  where
    instructionPreamble :: IO ()
    instructionPreamble =
      sayWrapped
        ""
        ""
        "Teaching mode: one block for each instruction. Read the `=>` line first; it says what the instruction did. The sections under it are always in the same order, so you can skip to the one you want. `new here` explains a term the first time it appears. An instruction that runs again prints its `=>` line only; type `more` at the (spim) prompt to see a step in more detail."

-- | The step's header: where it is in the source, the instruction as
-- written, and the real instruction when the line became others
-- (C: @header_text@).
headerText :: StepFacts -> String
headerText facts
  | factsHasSource facts && factsPartCount facts == 1 && statementMnemonic (factsSource facts) /= statementMnemonic (factsReal facts) =
      take 319 (printf "%-38s (assembled as: %s)" left (factsRealText facts))
  | factsHasSource facts && factsPartCount facts > 1 =
      take 319 (printf "%-38s (%d of %d: %s)" left (factsPart facts) (factsPartCount facts) (factsRealText facts))
  | otherwise = left
  where
    left :: String
    left
      | factsHasSource facts = take 175 (printf "line %-4d %s" (factsLine facts) (factsSourceText facts))
      | otherwise = take 175 (printf "0x%08x %s" (factsProgramCounter facts) (factsRealText facts))

-- | The outcome a step leads with: its source line's when the step ends
-- the line, else the real instruction's (C: @leading_outcome@).
leadingOutcome :: StepFacts -> String
leadingOutcome facts = if factsEndsLine facts then factsLineOutcome facts else factsRealOutcome facts

-- | The machine's account of the step (C: @say_machine_prose@).
sayMachineProse :: Spim -> StepFacts -> IO ()
sayMachineProse s facts = do
  let describesPseudo :: Bool
      describesPseudo = factsPart facts == 1 && factsFromPseudo facts
      from :: String
      from = fromMaybe "" (instructionExpansionOf (factsInstruction facts))
  when describesPseudo $
    forM_ (pseudoDescription from) $ \description ->
      saySection "machine" (take 639 ("`" ++ from ++ "`: " ++ description))
  snapshot :: Snapshot <- saveSnapshot s
  delayed :: Bool <- get (optionDelayedBranches s)
  let prose :: String
      prose = machineProse snapshot delayed (factsInstruction facts)
      heading :: String
      heading = "What it did:"
      afterHeading :: String -> String
      afterHeading text
        | null text = prose
        | heading `isPrefixOf` text = drop (length heading) text
        | otherwise = afterHeading (drop 1 text)
      -- Spell the registers one way, in at most 2047 bytes.
      respell :: Int -> String -> String
      respell used text = case text of
        _ | used + 8 >= 2048 -> []
        '$' : 'r' : '0' : more -> "$zero" ++ respell (used + 5) more
        c : more -> c : respell (used + 1) more
        [] -> []
  saySection (if describesPseudo then "" else "machine") (respell 0 (afterHeading prose))

-- | One line for an instruction that has run before (C: @say_repeat@).
sayRepeat :: StepFacts -> IO ()
sayRepeat facts =
  when (factsEndsLine facts || factsRaisedException facts) $
    say
      ( printf
          "%-9s %-28s => %s   (pass %d)\n"
          place
          (if factsHasSource facts then factsSourceText facts else factsRealText facts)
          (leadingOutcome facts)
          (factsExecutionCount facts)
      )
  where
    place :: String
    place
      | factsHasSource facts = printf "line %d" (factsLine facts)
      | otherwise = printf "0x%08x" (factsProgramCounter facts)

-- | The full block for a step, at level 2 or 3 (C: @say_block@).
sayBlock :: Spim -> StepFacts -> ViewDepth -> Bool -> IO ()
sayBlock s facts depth force = do
  tops :: Tops <- readTops s
  files :: Files <- filesOf s
  high :: Int32 <- get (registerMultiplyDivideHigh s)
  low :: Int32 <- get (registerMultiplyDivideLow s)
  say (headerText facts ++ "\n")
  say ("  => " ++ leadingOutcome facts ++ "\n")
  let cText :: String
      cText = if factsPartCount facts > 1 || null (factsSourceC facts) then factsRealC facts else factsSourceC facts
  unless (null cText) $ saySection "in C" cText
  let sayRead :: String -> RegisterFact -> IO String
      sayRead label fact = do
        saySection label (take 95 (printf "$%s = %s" (registerName (registerFactNumber fact)) (take 47 (valueText tops (registerFactBefore fact) depth True))))
        pure ""
  afterReads :: String <- foldlM' sayRead "read" (factsReads facts)
  -- The memory a load read or a store wrote, with the sum that gives its
  -- address.
  let variable :: Maybe String
      variable =
        if factsHasReal facts
          then sourceVariable files (factsFile facts) (factsLine facts) (operandText (operandAt (factsReal facts) 1))
          else Nothing
      widthName :: String
      widthName = case factsMemoryWidth facts of
        4 -> "word"
        2 -> "half"
        _ -> "byte"
      memory :: String
      memory
        | factsMemoryWidth facts == 0 = ""
        | otherwise =
            take 319 $
              printf
                "%s%sthe %s at 0x%08x ($%s %c %d)"
                (fromMaybe "" variable)
                (if isJust variable then ", " else "" :: String)
                widthName
                (factsMemoryAddress facts)
                (registerName (factsMemoryBase facts))
                (if factsMemoryOffset facts < 0 then '-' else '+')
                (abs (toInteger (factsMemoryOffset facts)))
  when (factsReadsMemory facts && not (factsRaisedException facts)) $
    saySection afterReads (take 383 (memory ++ ": " ++ take 47 (valueText tops (factsMemoryAfter facts) depth True)))
  let sayWrite :: String -> RegisterFact -> IO String
      sayWrite label fact = do
        let name :: String
            name = registerName (registerFactNumber fact)
            oldValue :: String
            oldValue = take 47 (valueText tops (registerFactBefore fact) depth False)
            newValue :: String
            newValue = take 47 (valueText tops (registerFactAfter fact) depth True)
        saySection
          label
          ( take 127 $
              if registerFactBefore fact /= registerFactAfter fact
                then printf "$%s: %s -> %s" name oldValue newValue
                else printf "$%s = %s (the value it already held)" name newValue
          )
        pure ""
  afterWrites :: String <- foldlM' sayWrite "wrote" (factsWrites facts)
  afterMemory :: String <-
    if factsWritesMemory facts
      then do
        let oldValue :: String
            oldValue = take 47 (valueText tops (factsMemoryBefore facts) depth False)
            newValue :: String
            newValue = take 47 (valueText tops (factsMemoryAfter facts) depth True)
        saySection
          afterWrites
          ( take 447 $
              if factsMemoryBefore facts /= factsMemoryAfter facts
                then printf "%s: %s -> %s" memory oldValue newValue
                else printf "%s: %s (the value it already held)" memory newValue
          )
        pure ""
      else pure afterWrites
  afterHighLow :: String <-
    if factsHighChanged facts || factsLowChanged facts
      then saySection afterMemory (printf "LO = %d, HI = %d" low high) >> pure ""
      else pure afterMemory
  unless (null afterHighLow) $ saySection afterHighLow "nothing"
  place :: String <- take 47 <$> placeName s (factsNextProgramCounter facts)
  let exits :: Bool
      exits = factsIsSyscall facts && (factsSyscallNumber facts == 10 || factsSyscallNumber facts == 17)
      next :: String
      next
        | exits = "nothing: the program has ended"
        | factsRaisedException facts = "the exception handler"
        | factsInDelaySlot facts = "decided by the branch or jump just before this line: this is its delay slot"
        | otherwise = take 95 (printf "%s   (PC 0x%08x)" place (factsNextProgramCounter facts))
  saySection "next" next
  sayNewTerms s facts (if depth == DepthMachine then 3 else 2) force
  sayStackPicture s facts force
  when (depth == DepthMachine) $ sayMachineProse s facts
  -- A command to try, when the step touched memory the REPL can show.
  when (factsMemoryWidth facts /= 0 && factsHasReal facts) $ do
    let command :: String
        command = take 71 ("print " ++ operandText (operandAt (factsReal facts) 1))
    addSuggestion s command
    saySection "try" command
  say "\n"

-- | The encoding view the session shows after a step at a level
-- (C: @encoding_for@).
encodingFor :: Teaching -> ExplainEncoding
encodingFor t
  | teachingEncoding t /= EncodingByLevel = teachingEncoding t
  | teachingLevel t == 3 = EncodingBox
  | teachingLevel t >= 4 = EncodingDecode
  | otherwise = EncodingOff

-- | The instruction's encoding as a field box.
sayBitLayout :: Spim -> Instruction -> IO ()
sayBitLayout s i = do
  snapshot :: Snapshot <- saveSnapshot s
  encoding :: Int32 <- instructionEncodeIO i
  writeError (bitLayout (snapshotProgramCounter snapshot) (fromIntegral encoding) (opcodeTokenName (instructionOpcode i)))

-- | The instruction's encoding as decode frames.
sayDecodingSteps :: Spim -> Instruction -> IO ()
sayDecodingSteps s i = do
  snapshot :: Snapshot <- saveSnapshot s
  delayed :: Bool <- get (optionDelayedBranches s)
  encoding :: Int32 <- instructionEncodeIO i
  writeError (decodingSteps (snapshotProgramCounter snapshot) delayed (fromIntegral encoding) (opcodeTokenName (instructionOpcode i)))

-- | The names the encoding views print, and what each means: the formats,
-- then the fields (C: @field_texts@).
fieldTexts :: [String]
fieldTexts =
  [ "R-type: the layout of an instruction whose operands are all registers.",
    "I-type: the layout of an instruction that holds a 16-bit constant.",
    "J-type: the layout of `j` and `jal`, which hold the place to jump to.",
    "opcode: operation code, the first 6 of the instruction's 32 bits: which instruction this is, or which group of instructions it belongs to.",
    "rs: register source, the number of a register the instruction reads.",
    "rt: register target. In an R-type instruction it is a second register to read; in a load, or arithmetic with a constant, it is the destination. The `here` line under the fields says which.",
    "rd: register destination, the register an R-type instruction writes.",
    "shamt: shift amount, how many places a shift moves the bits; 0 in other instructions.",
    "funct: function, which instruction of the opcode's group this is.",
    "immediate (or imm): a constant stored in the instruction itself.",
    "target: the address to jump to, divided by 4."
  ]

-- | Explain the names a layout's fields have, each once in the session, or
-- all of them when forced (C: @say_field_names@).
sayFieldNames :: Spim -> Format -> Bool -> IO ()
sayFieldNames s format force = do
  let used :: [Int]
      used = case format of
        FormatR -> [0, 3, 4, 5, 6, 7, 8]
        FormatI -> [1, 3, 4, 5, 9]
        FormatJ -> [2, 3, 10]
      sayField :: String -> (Int, String) -> IO String
      sayField label (field, text) = do
        t :: Teaching <- get (teaching s)
        if field `elem` used && (force || not (Set.member field (teachingFieldsSeen t)))
          then do
            saySection label text
            set (teaching s) t {teachingFieldsSeen = Set.insert field (teachingFieldsSeen t)}
            pure ""
          else pure label
  label :: String <- foldlM' sayField "fields" (zip [0 ..] fieldTexts)
  when (null label) $ say "\n"

-- | An instruction's encoding: the field names not yet explained, the
-- drawing, then what each register field does in this instruction
-- (C: @say_encoding@).
sayEncoding :: Spim -> Instruction -> (Spim -> Instruction -> IO ()) -> Bool -> IO ()
sayEncoding s i draw force = do
  encoding :: Int32 <- instructionEncodeIO i
  let described :: Maybe (Format, String)
      described = fieldRoles (fromIntegral encoding)
  forM_ described $ \(format, _) -> sayFieldNames s format force
  draw s i
  forM_ described $ \(_, roles) -> unless (null roles) $ saySection "here" roles

-- | A stack picture: its heading, then its lines between the two ends.
sayPicture :: String -> [String] -> IO ()
sayPicture heading picture = do
  saySection "stack" heading
  say "               higher addresses\n"
  forM_ picture $ \line -> say ("                 " ++ line ++ "\n")
  say "               lower addresses\n"

-- | The words between two values of @$sp@, each with what happened to it;
-- @$sp@ now holds the low one when the stack grew
-- (C: @say_stack_change@).
--
-- >>> mapM_ putStrLn (stackChange 0x100 0xf8 True)
-- 0x00000100  <- $sp was here
-- 0x000000fc  new word
-- 0x000000f8  new word  <- $sp is here now
-- >>> length (stackChange 0x100 0x80 False)
-- 5
stackChange :: Word32 -> Word32 -> Bool -> [String]
stackChange high low grew =
  printf "0x%08x  <- $sp %s" high (if grew then "was here" else "is here now" :: String)
    : concatMap wordLine [1 .. count]
  where
    count :: Word32
    count = (high - low) `div` 4
    wordLine :: Word32 -> [String]
    wordLine n
      -- A picture lists at most six words before it leaves some out.
      | count > 6 && n == 3 = [printf "...         (%d more words)" (count - 3)]
      | count > 6 && n > 2 && n < count = []
      | otherwise = [printf "0x%08x  %s%s" (high - 4 * n) (if grew then "new word" else "given back" :: String) (mark n)]
    mark :: Word32 -> String
    mark n
      | n < count = ""
      | grew = "  <- $sp is here now"
      | otherwise = "  <- $sp was here"

-- | A routine's frame, from @$fp@ down to @$sp@, each word with the name a
-- lookup by slot gives it (C: @say_frame@).
--
-- >>> mapM_ putStrLn (frameWords (`lookup` [("-4($fp)", "i")]) 0x100 0xf4)
-- 0x00000100  <- $fp
-- 0x000000fc  -4($fp)   i
-- ...         (1 word with no name)
-- 0x000000f4  -12($fp)   <- $sp
frameWords :: (String -> Maybe String) -> Word32 -> Word32 -> [String]
frameWords nameOf frame stack = printf "0x%08x  <- $fp" frame : go 0 [1 .. count]
  where
    count :: Word32
    count = (frame - stack) `div` 4
    go :: Int -> [Word32] -> [String]
    go unnamed remaining = case remaining of
      [] -> []
      n : more ->
        let slot :: String
            slot = printf "-%d($fp)" (4 * n)
            name :: Maybe String
            name = nameOf slot
            line :: String
            line =
              printf "0x%08x  %-9s" (frame - 4 * n) slot
                ++ maybe "" ((' ' :) . take 30) name
                ++ (if n == count then "  <- $sp" else "")
         in if isJust name || n == count
              then gap unnamed ++ line : go 0 more
              else go (unnamed + 1) more
    gap :: Int -> [String]
    gap unnamed
      | unnamed == 0 = []
      | otherwise = [printf "...         (%d word%s with no name)" unnamed (if unnamed == 1 then "" else "s" :: String)]

-- | Draw the stack when the step moved @$sp@ or set up @$fp@, the first
-- time each happens, or whenever forced (C: @say_stack_picture@).
sayStackPicture :: Spim -> StepFacts -> Bool -> IO ()
sayStackPicture s facts force = do
  files :: Files <- filesOf s
  stack :: Word32 <- fromIntegral <$> getGeneralPurposeRegister s 29
  let drawOnce :: StackPicture -> IO () -> IO ()
      drawOnce picture draw = do
        t :: Teaching <- get (teaching s)
        when (force || not (Set.member picture (teachingPicturesShown t))) $ do
          draw
          set (teaching s) t {teachingPicturesShown = Set.insert picture (teachingPicturesShown t)}
      -- The largest change of $sp, in bytes, that is taken for a frame.
      isFrameSize :: Word32 -> Bool
      isFrameSize bytes = bytes /= 0 && bytes <= 0x10000 && bytes `mod` 4 == 0
      place :: Maybe (Int, Int)
      place = if factsHasSource facts then Just (factsFile facts, factsLine facts) else Nothing
      owner :: String
      owner = maybe "this function" keptText (place >>= uncurry (sourceRoutine files))
  forM_ (factsWrites facts) $ \fact -> do
    let before :: Word32
        before = fromIntegral (registerFactBefore fact)
        after :: Word32
        after = fromIntegral (registerFactAfter fact)
        grew :: Bool
        grew = after < before
    case registerFactNumber fact of
      29 ->
        when (isFrameSize (max before after - min before after)) $
          drawOnce (if grew then PictureGrowth else PictureRelease) $
            sayPicture
              ( if grew
                  then "the stack grows downward: the new words have lower addresses."
                  else "the function gives its words back; the next call will use them again."
              )
              (stackChange (max before after) (min before after) grew)
      -- A load of $fp puts the caller's back: not this routine's frame.
      30 ->
        when (not (factsReadsMemory facts) && after > stack && isFrameSize (after - stack)) $
          drawOnce PictureFrame $
            sayPicture
              (take 159 (take 64 owner ++ "'s part of the stack, called its frame. $fp stays at one end of it while the function runs."))
              (frameWords (\slot -> place >>= \(file, line) -> sourceVariable files file line slot) after stack)
      _ -> pure ()

-- | Set how far @more@ has shown the last step.
setLastDepth :: Spim -> ViewDepth -> IO ()
setLastDepth s depth = modify (teaching s) (\t -> t {teachingLastDepth = depth})

-- | The instruction view, and its encoding view (C: @say_instruction_view@).
sayInstructionView :: Spim -> StepFacts -> ViewDepth -> IO ()
sayInstructionView s facts depth = do
  sayPreamble s depth
  if factsExecutionCount facts > 1
    then sayRepeat facts >> setLastDepth s depth
    else do
      sayBlock s facts depth False
      setLastDepth s depth
      t :: Teaching <- get (teaching s)
      case encodingFor t of
        EncodingBox -> do
          sayEncoding s (factsInstruction facts) sayBitLayout False
          say "\n"
          setLastDepth s DepthBox
        EncodingDecode -> do
          sayEncoding s (factsInstruction facts) sayDecodingSteps False
          say "\n"
          setLastDepth s DepthDecode
        EncodingOff -> pure ()
        EncodingByLevel -> pure ()

-- ------------ the C view ------------

-- | The C view's line for a step (C: @say_c_view@).
sayCView :: Spim -> StepFacts -> IO ()
sayCView s facts = do
  sayPreamble s DepthC
  setLastDepth s DepthC
  when (factsEndsLine facts || factsRaisedException facts) $ do
    files :: Files <- filesOf s
    let routine :: Maybe Kept
        routine = routineOf files facts
    shown :: Maybe Kept <- teachingShownRoutine <$> get (teaching s)
    forM_ routine $ \kept ->
      when (Just kept /= shown) $ do
        say ("in " ++ keptText kept ++ ":\n")
        modify (teaching s) (\t -> t {teachingShownRoutine = Just kept, teachingShownHeadingLine = -1})
    let heading :: Maybe String
        heading = fst (sourceHeading files (factsFile facts) (factsLine facts))
        headingLine :: Int
        headingLine = snd (sourceHeading files (factsFile facts) (factsLine facts))
        here :: Maybe Kept
        here = sourceLabel files (factsFile facts) (factsLine facts)
    forM_ here $ \label ->
      when (maybe True ((/= keptText label) . keptText) routine) $ say (keptText label ++ ":\n")
    t :: Teaching <- get (teaching s)
    when (headingLine /= teachingShownHeadingLine t || factsFile facts /= teachingShownFile t || teachingPassAnnounced t) $ do
      forM_ heading $ \text -> say (text ++ "\n")
      modify (teaching s) (\t' -> t' {teachingShownHeadingLine = headingLine, teachingShownFile = factsFile facts, teachingPassAnnounced = False, teachingShownStatementLine = -1})
    -- A bracket's C statement heads its instructions, indented under the
    -- group's heading, unless it says the same as the heading.
    let statement :: Maybe String
        statementLine :: Int
        (statement, statementLine) = sourceStatement files (factsFile facts) (factsLine facts)
    shownStatementLine :: Int <- teachingShownStatementLine <$> get (teaching s)
    forM_ statement $ \text ->
      when (statementLine /= shownStatementLine) $ do
        when (heading /= Just text) $ say ("  " ++ text ++ "\n")
        modify (teaching s) (\t' -> t' {teachingShownStatementLine = statementLine})
    let number :: String
        number = if factsLine facts /= 0 then show (factsLine facts) else ""
    say
      ( printf
          "%5s  %-26s %-30s %s\n"
          number
          (if factsHasSource facts then factsSourceText facts else factsRealText facts)
          (if factsHasSource facts then factsSourceC facts else factsRealC facts)
          (factsLineOutcome facts)
      )
    -- A transfer backward to a label starts another pass of a loop.
    when (factsTransfers facts && not (factsRaisedException facts) && factsNextProgramCounter facts <= factsProgramCounter facts) $ do
      place :: Maybe (Int, Int) <- locate s (factsNextProgramCounter facts)
      let label :: Maybe Kept
          label = place >>= uncurry (sourceLabel files)
          kind :: StatementKind
          kind = if factsHasSource facts then statementKind (factsSource facts) else StatementUnknown
      forM_ label $ \kept ->
        when (kind == StatementBranch || kind == StatementGoto) $ do
          pass :: Int <- countRun s (factsNextProgramCounter facts .|. 1)
          say (printf "pass %d of the loop at %s\n" (pass + 1) (keptText kept))
          modify (teaching s) (\t' -> t' {teachingPassAnnounced = True})

-- ------------ the practice view ------------

-- | A debugger's register display (C: @say_practice@).
sayPractice :: Spim -> StepFacts -> IO ()
sayPractice s facts = do
  t :: Teaching <- get (teaching s)
  tops :: Tops <- readTops s
  high :: Int32 <- get (registerMultiplyDivideHigh s)
  low :: Int32 <- get (registerMultiplyDivideLow s)
  live :: UArray Int Int32 <- liveRegisters s
  let marked :: Bool
      marked = teachingPractice t == PracticeMarked
      before :: Snapshot
      before = teachingSnapshot t
  say ("\n" ++ headerText facts ++ "\n")
  say (printf "  pc 0x%08x   hi %d   lo %d\n" (factsNextProgramCounter facts) high low)
  forM_ [0 .. 31] $ \n -> do
    let cell :: String
        cell =
          take 63 $
            printf
              "%s%s %s"
              (if marked && live ! n /= snapshotRegisters before ! n then "*" else " " :: String)
              (registerName n)
              (take 31 (valueText tops (live ! n) DepthInstruction False))
    say (printf " %-18s%s" cell (if n `mod` 4 == (3 :: Int) then "\n" else "" :: String))
  when (marked && factsWritesMemory facts) $
    say (printf "  *memory 0x%08x: %d -> %d\n" (factsMemoryAddress facts) (factsMemoryBefore facts) (factsMemoryAfter facts))

-- ------------ the entry points ------------

-- | The level in effect: an encoding view asked for by flag needs the
-- instruction view at least (C: @effective_level@).
effectiveLevel :: Teaching -> Int
effectiveLevel t
  | teachingEncoding t `elem` [EncodingBox, EncodingDecode] && teachingLevel t < 2 = 2
  | otherwise = teachingLevel t

-- | The view of a level (C: @depth_of_level@).
depthOfLevel :: Int -> ViewDepth
depthOfLevel level
  | level <= 1 = DepthC
  | level == 2 = DepthInstruction
  | otherwise = DepthMachine

-- | Narrate a step in the view that is on; the flag says the step is the
-- system call that ends the program (C: @narrate@).
narrate :: Spim -> StepFacts -> Bool -> IO ()
narrate s facts0 atExit = do
  t0 :: Teaching <- get (teaching s)
  let markedPractice :: Bool
      markedPractice = teachingPractice t0 == PracticeMarked
      unmarkedPractice :: Bool
      unmarkedPractice = teachingPractice t0 == PracticeUnmarked
      depth :: ViewDepth
      depth = depthOfLevel (effectiveLevel t0)
  facts :: StepFacts <- describeOutcomes s facts0 (if teachingPractice t0 /= PracticeOff then DepthInstruction else depth)
  modify (teaching s) (\t -> t {teachingLastStep = Just facts})
  t :: Teaching <- get (teaching s)
  if not unmarkedPractice && not (isNarrated t facts)
    then do
      when (endsSkippedRun t facts) $ do
        unless markedPractice $ sayPreamble s depth
        flushSkipped s False
      noteSkipped s facts
      when atExit $ flushSkipped s True
    else do
      unless (markedPractice || unmarkedPractice) $ sayPreamble s depth
      flushSkipped s False
      modify (teaching s) (\t' -> t' {teachingUserCodeHasRun = True})
      if markedPractice || unmarkedPractice
        then sayPractice s facts
        else
          if depth == DepthC
            then sayCView s facts
            else sayInstructionView s facts depth

-- | Narrate the instruction just run, after the PC has moved on
-- (C: @explain_after@).
explainAfter :: Spim -> Instruction -> IO ()
explainAfter s i = do
  t :: Teaching <- get (teaching s)
  when (explainActive t) $ gather s i >>= \facts -> narrate s facts False

-- | Narrate the system call that ends the program, and how it ended
-- (C: @explain_program_exit@).
explainProgramExit :: Spim -> Instruction -> IO ()
explainProgramExit s i = do
  t :: Teaching <- get (teaching s)
  when (explainActive t) $ do
    facts :: StepFacts <- gather s i
    narrate s facts True
    flushSkipped s True
    first :: Int <- get (firstBadException s)
    returned :: Int32 <- get (spimReturnValue s)
    let status :: Int
        status = if first /= -1 && returned == 0 then 128 + first else fromIntegral returned
    say $
      if status /= fromIntegral returned
        then printf "\nThe program exited with status %d (128 + exception code %d: an exception occurred earlier in the run).\n" status first
        else printf "\nThe program exited with status %d.\n" status

-- | Set the level from the REPL, and say so (C: @explain_set_level@).
explainSetLevel :: Spim -> Int -> IO ()
explainSetLevel s level = do
  modify (teaching s) (\t -> t {teachingLevel = level})
  say (if level == 0 then "Teaching mode is off.\n" else printf "Teaching mode is at level %d.\n" level)

-- | Narrate only the steps that touch a register (a number) or a C
-- variable (-1 and a name); -1 and Nothing narrates every step
-- (C: @explain_watch@).
explainWatch :: Spim -> Int -> Maybe String -> IO ()
explainWatch s registerNumber variable
  | registerNumber == 0 = say "$zero always holds 0, so no step writes it; watch another register.\n"
  | otherwise = do
      let watched :: Int
          watched = if registerNumber >= 0 then registerNumber else -1
          name :: String
          name = if registerNumber < 0 then take 63 (fromMaybe "" variable) else ""
      modify (teaching s) (\t -> t {teachingWatchRegister = watched, teachingWatchVariable = name})
      say $ case () of
        _
          | watched /= -1 -> printf "Narrating only the steps that read or write $%s.\n" (registerName watched)
          | not (null name) -> printf "Narrating only the steps that read or write the variable %s.\n" name
          | otherwise -> "Narrating every step.\n"
      t :: Teaching <- get (teaching s)
      unless (explainActive t) $ say "The teaching mode is off; `explain 1` turns it on.\n"

-- | Show the last step one view deeper (C: @explain_more@).
explainMore :: Spim -> IO ()
explainMore s = do
  t :: Teaching <- get (teaching s)
  case teachingLastStep t of
    Nothing -> say "No step to show in more detail yet; `step` first.\n"
    Just facts -> case teachingLastDepth t of
      DepthC -> sayBlock s facts DepthInstruction True >> setLastDepth s DepthInstruction
      DepthInstruction -> sayBlock s facts DepthMachine True >> setLastDepth s DepthMachine
      DepthMachine -> sayEncoding s (factsInstruction facts) sayBitLayout True >> setLastDepth s DepthBox
      DepthBox -> sayEncoding s (factsInstruction facts) sayDecodingSteps False >> setLastDepth s DepthDecode
      DepthDecode -> say "Nothing deeper to show for this step.\n"

-- | Add the comma-separated routines of @-explain-only@, at most 16 in
-- all (C: @explain_only@).
--
-- >>> onlyRoutines ["main"] "sum,,count"
-- ["main","sum","count"]
explainOnly :: Spim -> String -> IO ()
explainOnly s labels = modify (teaching s) (\t -> t {teachingOnly = onlyRoutines (teachingOnly t) labels})

-- | The routines after adding a comma-separated list, at most 16.
onlyRoutines :: [String] -> String -> [String]
onlyRoutines routines labels = take (max (length routines) 16) (routines ++ filter (not . null) (splitCommas labels))
  where
    splitCommas :: String -> [String]
    splitCommas text = case break (== ',') text of
      (name, _ : more) -> name : splitCommas more
      (name, []) -> [name]
