-- | The teaching mode: the snapshot taken before each instruction, the
-- per-opcode machine prose, the encoding diagrams, and the categories,
-- modifiers and pseudo-instruction descriptions (C: src/explain.c).
--
-- The C engine writes its prose and diagrams to @message_out@ and the
-- views capture the prose; here each is a function giving the text.  The
-- text holds multi-byte characters (an em dash, the box lines), and this
-- port's strings are bytes, so each is UTF-8 encoded ('utf8') before it is
-- returned: every value put into one is ASCII.
module Explain
  ( utf8,
    explainActive,
    explainPeek,
    explainBefore,
    saveSnapshot,
    restoreSnapshot,
    addSuggestion,
    machineProse,
    bitLayout,
    decodingSteps,
    Format (..),
    fieldRoles,
    instructionCategory,
    instructionModifiers,
    pseudoDescription,
  )
where

import Data.Array.Unboxed (listArray, (!))
import Data.Bits (complement, shiftL, shiftR, testBit, (.&.), (.|.))
import Data.Char (chr, isAlphaNum, isAscii, ord)
import Data.Int (Int16, Int32)
import Data.Maybe (fromMaybe, isJust)
import Data.Word (Word16, Word32)
import ExplainC (registerName)
import ExplainTypes
import Memory
import OpcodeTables (opcodeOfToken)
import Opcodes
import Registers (getGeneralPurposeRegister)
import State
import Text.Printf (printf)
import Types

-- | Encode a string's characters as UTF-8 bytes, one 'Char' each.
--
-- >>> map ord (utf8 "a\8212")
-- [97,226,128,148]
utf8 :: String -> String
utf8 = concatMap encode
  where
    encode :: Char -> String
    encode c
      | n < 0x80 = [c]
      | n < 0x800 = map chr [0xc0 .|. (n `shiftR` 6), 0x80 .|. (n .&. 0x3f)]
      | n < 0x10000 = map chr [0xe0 .|. (n `shiftR` 12), 0x80 .|. ((n `shiftR` 6) .&. 0x3f), 0x80 .|. (n .&. 0x3f)]
      | otherwise = map chr [0xf0 .|. (n `shiftR` 18), 0x80 .|. ((n `shiftR` 12) .&. 0x3f), 0x80 .|. ((n `shiftR` 6) .&. 0x3f), 0x80 .|. (n .&. 0x3f)]
      where
        n :: Int
        n = ord c

-- | True when any view is on (C: @explain_active@).
--
-- >>> explainActive initialTeaching
-- False
-- >>> explainActive initialTeaching {teachingEncoding = EncodingBox}
-- True
explainActive :: Teaching -> Bool
explainActive t =
  teachingLevel t > 0
    || teachingPractice t /= PracticeOff
    || teachingEncoding t == EncodingBox
    || teachingEncoding t == EncodingDecode

-- | Memory as the narration reads it: 1, 2 or 4 bytes, zero-extended for 1
-- and 2.  Raises no exception and grows no segment; a location outside
-- every segment, or misaligned, reads as 0 (C: @explain_peek@ and
-- @memory_peek@).
explainPeek :: Spim -> Word32 -> Int -> IO Int32
explainPeek s address width = case width of
  1 -> (.&. 0xff) <$> memoryPeek s address 0
  2 -> (.&. 0xffff) <$> memoryPeek s address 1
  _ -> memoryPeek s address 3

-- | The opcode of an instruction, if it has one.
opcodeOf :: Instruction -> Maybe Opcode
opcodeOf = opcodeOfToken . instructionOpcode

-- | Record what the instruction about to run will change, before the
-- dispatch (C: @explain_before@): the registers, HI, LO, the PC, and the
-- memory a store replaces.  Clears the tab-completion suggestions.
explainBefore :: Spim -> Instruction -> Word32 -> IO ()
explainBefore s i address = do
  t :: Teaching <- get (teaching s)
  if not (explainActive t)
    then pure ()
    else do
      registers :: [Int32] <- mapM (getGeneralPurposeRegister s) [0 .. 31]
      high :: Int32 <- get (registerMultiplyDivideHigh s)
      low :: Int32 <- get (registerMultiplyDivideLow s)
      let base :: Int
          base = instructionBase i
          offset :: Int32
          offset = fromIntegral (instructionImmediate i)
          effective :: Word32
          effective = fromIntegral ((registers !! base) + offset)
      memory :: Maybe (Word32, Int32) <- case opcodeOf i of
        Just op
          | op `elem` [TOKEN_SW_OPCODE, TOKEN_SH_OPCODE, TOKEN_SB_OPCODE, TOKEN_SC_OPCODE] -> do
              let width :: Int
                  width
                    | op == TOKEN_SB_OPCODE = 1
                    | op == TOKEN_SH_OPCODE = 2
                    | otherwise = 4
              value :: Int32 <- explainPeek s effective width
              pure (Just (effective, value))
          | op == TOKEN_SWL_OPCODE || op == TOKEN_SWR_OPCODE -> do
              let aligned :: Word32
                  aligned = effective .&. complement 3
              value :: Int32 <- explainPeek s aligned 4
              pure (Just (aligned, value))
        _ -> pure Nothing
      let old :: Snapshot
          old = teachingSnapshot t
          snapshot :: Snapshot
          snapshot =
            Snapshot
              { snapshotRegisters = listArray (0, 31) registers,
                snapshotHigh = high,
                snapshotLow = low,
                snapshotProgramCounter = address,
                snapshotHasMemory = isJust memory,
                snapshotMemoryAddress = maybe (snapshotMemoryAddress old) fst memory,
                snapshotMemoryValue = maybe (snapshotMemoryValue old) snd memory
              }
      set (teaching s) t {teachingSnapshot = snapshot, teachingSuggestions = []}

-- | The snapshot, to keep around a delay slot (C: @explain_save_snapshot@).
saveSnapshot :: Spim -> IO Snapshot
saveSnapshot s = teachingSnapshot <$> get (teaching s)

-- | Put a kept snapshot back (C: @explain_restore_snapshot@).
restoreSnapshot :: Spim -> Snapshot -> IO ()
restoreSnapshot s snapshot = modify (teaching s) (\t -> t {teachingSnapshot = snapshot})

-- | Offer a command to the REPL's tab completion for the step just shown;
-- at most 16 (C: @explain_add_suggestion@).
addSuggestion :: Spim -> String -> IO ()
addSuggestion s command = modify (teaching s) $ \t ->
  if length (teachingSuggestions t) >= 16 then t else t {teachingSuggestions = teachingSuggestions t ++ [command]}

-- ------------ the machine prose ------------

-- | Rewrite the placeholders @$rs@, @$rt@ and @$rd@ to the registers the
-- instruction uses; -1 leaves one as written
-- (C: @substitute_field_registers@).
--
-- >>> substituteFieldRegisters "computed $rs + $rt; $rd" 8 9 (-1)
-- "computed $t0 + $t1; $rd"
substituteFieldRegisters :: String -> Int -> Int -> Int -> String
substituteFieldRegisters text sourceRegister targetRegister destinationRegister = go text
  where
    go :: String -> String
    go string = case string of
      '$' : 'r' : field : rest
        | field `elem` "std" && boundary rest && inRange (number field) ->
            '$' : registerName (number field) ++ go rest
      c : rest -> c : go rest
      [] -> []
    boundary :: String -> Bool
    boundary rest = case rest of
      c : _ -> not ((isAscii c && isAlphaNum c) || c == '_')
      [] -> True
    number :: Char -> Int
    number field = case field of
      's' -> sourceRegister
      't' -> targetRegister
      _ -> destinationRegister
    inRange :: Int -> Bool
    inRange r = r >= 0 && r < 32

-- | The per-opcode prose for the instruction just run, its "What it did:"
-- heading included (C: @explain_write_machine_prose@ and
-- @render_dispatch@).  The registers it read come from the snapshot; the
-- flag says whether branches are delayed.
--
-- The em dash is three bytes; the example leaves them out:
--
-- >>> putStr (filter isAscii (machineProse emptySnapshot False (setTargetRegister 8 (emptyInstruction (opcodeToken TOKEN_LUI_OPCODE)))))
--   What it did:
--     Load Upper Immediate  placed the 16-bit immediate into the
--     upper 16 bits of $t0, zeroing the lower 16. Often paired with
--     `ori` to construct a full 32-bit constant.
machineProse :: Snapshot -> Bool -> Instruction -> String
machineProse snapshot delayed i = utf8 (if known then "  What it did:\n" ++ body else body)
  where
    sourceRegister :: Int
    sourceRegister = instructionSourceRegister i
    targetRegister :: Int
    targetRegister = instructionTargetRegister i
    destinationRegister :: Int
    destinationRegister = instructionDestinationRegister i
    shiftAmount :: Int
    shiftAmount = instructionShiftAmount i
    base :: Int
    base = instructionBase i
    offset :: Int16
    offset = instructionImmediate i
    before :: Int -> Int32
    before n = snapshotRegisters snapshot ! n
    effectiveAddress :: Word32
    effectiveAddress = fromIntegral (before base + fromIntegral offset)
    name :: Int -> String
    name = registerName
    r3 :: String -> String -> String
    r3 label text =
      printf "    %s — %s; the result was placed in $%s.\n" label (substituteFieldRegisters text sourceRegister targetRegister destinationRegister) (name destinationRegister)
    i2 :: String -> String -> String
    i2 label text =
      printf "    %s — %s; the result was placed in $%s.\n" label (substituteFieldRegisters text sourceRegister targetRegister (-1)) (name targetRegister)
    shift :: String -> String -> String
    shift label text =
      printf
        "    %s — %s by %d bit%s; the result was placed in $%s.\n"
        label
        (substituteFieldRegisters text (-1) targetRegister destinationRegister)
        shiftAmount
        (if shiftAmount == 1 then "" else "s" :: String)
        (name destinationRegister)
    effectiveLine :: String
    effectiveLine =
      let sign :: String
          sign = if offset < 0 then "-" else "+"
          absolute :: Int
          absolute = abs (fromIntegral offset)
       in printf
            "    Effective address = $%s %s %d  =  0x%08x %s %d  =  0x%08x.\n"
            (name base)
            sign
            absolute
            (fromIntegral (before base) :: Word32)
            sign
            absolute
            effectiveAddress
    load :: String -> String -> String
    load label text =
      printf "    %s — read %s from memory at the effective address; placed the result in $%s.\n" label text (name targetRegister) ++ effectiveLine
    store :: String -> String -> String
    store label text =
      printf "    %s — wrote %s from $%s into memory at the effective address.\n" label text (name targetRegister) ++ effectiveLine
    loadUnaligned :: String -> String -> String
    loadUnaligned label text =
      printf "    %s — merged %s into $%s; preserved the other bytes already there.\n" label text (name targetRegister)
        ++ effectiveLine
        ++ "    Typically paired with the matching opcode to assemble a full word from a potentially-misaligned address.\n"
    storeUnaligned :: String -> String -> String
    storeUnaligned label text =
      printf "    %s — wrote %s from $%s into the word containing the effective address; preserved the other bytes of that word.\n" label text (name targetRegister)
        ++ effectiveLine
        ++ "    Typically paired with the matching opcode to store a full word to a potentially-misaligned address.\n"
    floatingTarget :: Int
    floatingTarget = instructionFloatingPointTarget i
    loadFloatingPoint :: String -> Int -> String
    loadFloatingPoint label width =
      ( if width == 4
          then printf "    %s — read 4 bytes from memory at the effective address; placed the result in FP register $f%d.\n" label floatingTarget
          else printf "    %s — read 8 bytes from memory at the effective address; placed them in the FP register pair $f%d / $f%d.\n" label floatingTarget (floatingTarget + 1)
      )
        ++ effectiveLine
        ++ (if width == 8 then "    ldc1 in spim requires 4-byte alignment; real MIPS requires 8-byte alignment.\n" else "")
    storeFloatingPoint :: String -> Int -> String
    storeFloatingPoint label width =
      ( if width == 4
          then printf "    %s — wrote 4 bytes from FP register $f%d into memory at the effective address.\n" label floatingTarget
          else printf "    %s — wrote 8 bytes from the FP register pair $f%d / $f%d into memory at the effective address.\n" label floatingTarget (floatingTarget + 1)
      )
        ++ effectiveLine
        ++ (if width == 8 then "    sdc1 in spim requires 4-byte alignment; real MIPS requires 8-byte alignment.\n" else "")
    branchTarget :: Word32
    branchTarget = snapshotProgramCounter snapshot + fromIntegral (branchOffset i) + (if delayed then 4 else 0)
    jumpTarget :: Word32
    jumpTarget = (snapshotProgramCounter snapshot .&. 0xf0000000) .|. (instructionTarget i `shiftL` 2)
    outcome :: Bool -> String
    outcome taken = if taken then "true  →  branch was taken" else "false  →  branch was NOT taken"
    branch2 :: String -> String -> Bool -> String
    branch2 label symbol taken =
      printf "    %s — would transfer to 0x%08x if ($%s %s $%s).\n" label branchTarget (name sourceRegister) symbol (name targetRegister)
        ++ "  Comparison:\n"
        ++ printf "    %d %s %d  →  %s\n" (before sourceRegister) symbol (before targetRegister) (outcome taken)
    branch1 :: String -> String -> Bool -> String
    branch1 label symbol taken =
      printf "    %s — would transfer to 0x%08x if ($%s %s 0).\n" label branchTarget (name sourceRegister) symbol
        ++ "  Comparison:\n"
        ++ printf "    %d %s 0  →  %s\n" (before sourceRegister) symbol (outcome taken)
    hazardBarrier :: String
    hazardBarrier =
      "    The `.hb` (hazard barrier) form also waits until earlier\n    changes to processor state have taken effect; spim has no\n    such hazards, so it runs this as the plain jump.\n"
    syscallProse :: String
    syscallProse =
      "    System Call — invoked the kernel.  The call number was in $v0;\n    arguments were in $a0..$a3 (and $f12 for floats).\n"
        ++ case before 2 of
          1 -> "    $v0 = 1  →  print_int: printed the integer in $a0.\n  Output:\n    Wrote the integer to the console.\n"
          4 -> "    $v0 = 4  →  print_string: printed the null-terminated\n    string whose address was in $a0.\n  Output:\n    Wrote the string to the console.\n"
          5 -> "    $v0 = 5  →  read_int: read an integer from the console\n    and returned it in $v0.\n"
          8 -> "    $v0 = 8  →  read_string: read a string into the buffer\n    at $a0, up to $a1 bytes.\n"
          10 -> "    $v0 = 10 →  exit: halted the program.\n"
          11 -> "    $v0 = 11 →  print_char: printed the byte in $a0 as a character.\n  Output:\n    Wrote one character to the console.\n"
          v0 -> printf "    $v0 = %d (no detailed explanation for this syscall yet).\n" v0
    body :: String
    body = case opcodeOf i of
      Just TOKEN_ADD_OPCODE -> r3 "Add" "computed $rs + $rt as a signed sum; trapped on overflow"
      Just TOKEN_ADDU_OPCODE -> r3 "Add Unsigned" "computed $rs + $rt with no overflow trap"
      Just TOKEN_SUB_OPCODE -> r3 "Subtract" "computed $rs - $rt as a signed difference; trapped on overflow"
      Just TOKEN_SUBU_OPCODE -> r3 "Subtract Unsigned" "computed $rs - $rt with no overflow trap"
      Just TOKEN_AND_OPCODE -> r3 "Bitwise AND" "computed the bitwise AND of $rs and $rt"
      Just TOKEN_OR_OPCODE -> r3 "Bitwise OR" "computed the bitwise OR of $rs and $rt"
      Just TOKEN_XOR_OPCODE -> r3 "Bitwise XOR" "computed the bitwise XOR of $rs and $rt"
      Just TOKEN_NOR_OPCODE -> r3 "Bitwise NOR" "computed NOT($rs OR $rt)"
      Just TOKEN_SLT_OPCODE -> r3 "Set on Less Than (signed)" "set the destination to 1 if $rs < $rt (signed), else 0"
      Just TOKEN_SLTU_OPCODE -> r3 "Set on Less Than (unsigned)" "set the destination to 1 if $rs < $rt (unsigned), else 0"
      Just TOKEN_MUL_OPCODE -> r3 "Multiply (MIPS32)" "computed the low 32 bits of $rs * $rt"
      Just TOKEN_ADDI_OPCODE -> i2 "Add Immediate" "computed $rs + immediate; trapped on overflow"
      Just TOKEN_ADDIU_OPCODE -> i2 "Add Immediate Unsigned" "computed $rs + sign-extended immediate, no overflow trap"
      Just TOKEN_ANDI_OPCODE -> i2 "AND Immediate" "computed $rs AND zero-extended immediate"
      Just TOKEN_ORI_OPCODE -> i2 "OR Immediate" "computed $rs OR zero-extended immediate"
      Just TOKEN_XORI_OPCODE -> i2 "XOR Immediate" "computed $rs XOR zero-extended immediate"
      Just TOKEN_SLTI_OPCODE -> i2 "Set Less Than Immediate (signed)" "set destination to 1 if $rs < imm (signed)"
      Just TOKEN_SLTIU_OPCODE -> i2 "Set Less Than Immediate (unsigned)" "set destination to 1 if $rs < imm (unsigned)"
      Just TOKEN_LUI_OPCODE ->
        printf
          "    Load Upper Immediate — placed the 16-bit immediate into the\n    upper 16 bits of $%s, zeroing the lower 16. Often paired with\n    `ori` to construct a full 32-bit constant.\n"
          (name targetRegister)
      Just TOKEN_SLL_OPCODE
        | destinationRegister == 0 && targetRegister == 0 && shiftAmount == 0 ->
            "    No Operation. The processor took one cycle and did nothing.\n    (Encoded as `sll $0, $0, 0` — a shift of $zero with no destination.)\n"
        | otherwise -> shift "Shift Left Logical" "shifted $rt left, filling with 0"
      Just TOKEN_SRL_OPCODE -> shift "Shift Right Logical" "shifted $rt right, filling with 0"
      Just TOKEN_SRA_OPCODE -> shift "Shift Right Arithmetic" "shifted $rt right, filling with the sign bit"
      Just TOKEN_LW_OPCODE -> load "Load Word" "a 32-bit word"
      Just TOKEN_LB_OPCODE -> load "Load Byte (signed)" "one byte, sign-extended"
      Just TOKEN_LBU_OPCODE -> load "Load Byte Unsigned" "one byte, zero-extended"
      Just TOKEN_LH_OPCODE -> load "Load Halfword (signed)" "16 bits, sign-extended"
      Just TOKEN_LHU_OPCODE -> load "Load Halfword Unsigned" "16 bits, zero-extended"
      Just TOKEN_SW_OPCODE -> store "Store Word" "the 32-bit value"
      Just TOKEN_SB_OPCODE -> store "Store Byte" "the low 8 bits"
      Just TOKEN_SH_OPCODE -> store "Store Halfword" "the low 16 bits"
      Just TOKEN_LWL_OPCODE -> loadUnaligned "Load Word Left" "the high bytes of the addressed word"
      Just TOKEN_LWR_OPCODE -> loadUnaligned "Load Word Right" "the low bytes of the addressed word"
      Just TOKEN_SWL_OPCODE -> storeUnaligned "Store Word Left" "the high bytes of $rt"
      Just TOKEN_SWR_OPCODE -> storeUnaligned "Store Word Right" "the low bytes of $rt"
      Just TOKEN_LL_OPCODE ->
        printf "    Load Linked — read a 32-bit word from memory at the effective address; placed the result in $%s.\n" (name targetRegister)
          ++ effectiveLine
          ++ "    On real multiprocessor MIPS, ll also tags a link register so a subsequent sc can detect intervening writes.  In spim's single-threaded model, ll is just a plain word load.\n"
      Just TOKEN_SC_OPCODE ->
        printf "    Store Conditional — wrote the 32-bit value from $%s into memory at the effective address.\n" (name targetRegister)
          ++ effectiveLine
          ++ printf
            "    On real multiprocessor MIPS, sc only succeeds if no intervening write happened since the matching ll, and writes 1 (success) or 0 (failure) to $%s.  In spim, sc always succeeds and does NOT update $%s.\n"
            (name targetRegister)
            (name targetRegister)
      Just TOKEN_LWC1_OPCODE -> loadFloatingPoint "Load Word Coprocessor 1" 4
      Just TOKEN_LDC1_OPCODE -> loadFloatingPoint "Load Double Coprocessor 1" 8
      Just TOKEN_SWC1_OPCODE -> storeFloatingPoint "Store Word Coprocessor 1" 4
      Just TOKEN_SDC1_OPCODE -> storeFloatingPoint "Store Double Coprocessor 1" 8
      Just TOKEN_BEQ_OPCODE -> branch2 "Branch if Equal" "==" (before sourceRegister == before targetRegister)
      Just TOKEN_BNE_OPCODE -> branch2 "Branch if Not Equal" "!=" (before sourceRegister /= before targetRegister)
      Just TOKEN_BGEZ_OPCODE -> branch1 "Branch if Greater or Equal Zero" ">=" (before sourceRegister >= 0)
      Just TOKEN_BGTZ_OPCODE -> branch1 "Branch if Greater Than Zero" ">" (before sourceRegister > 0)
      Just TOKEN_BLEZ_OPCODE -> branch1 "Branch if Less or Equal Zero" "<=" (before sourceRegister <= 0)
      Just TOKEN_BLTZ_OPCODE -> branch1 "Branch if Less Than Zero" "<" (before sourceRegister < 0)
      Just TOKEN_J_OPCODE -> printf "    Jump — jumped unconditionally to 0x%08x.\n" jumpTarget
      Just TOKEN_JAL_OPCODE ->
        printf "    Jump and Link — saved the return address into $ra,\n    then jumped to 0x%08x.\n" jumpTarget
          ++ "    (Standard subroutine call: $ra holds the return address.)\n"
      Just op
        | op == TOKEN_JR_OPCODE || op == TOKEN_JR_HB_OPCODE ->
            printf
              "    Jump Register — jumped to the address held in $%s.\n    (Used to return from a subroutine when $rs == $ra.)\n    Destination = 0x%08x.\n"
              (name sourceRegister)
              (fromIntegral (before sourceRegister) :: Word32)
              ++ (if op == TOKEN_JR_HB_OPCODE then hazardBarrier else "")
        | op == TOKEN_JALR_OPCODE || op == TOKEN_JALR_HB_OPCODE ->
            printf
              "    Jump and Link Register — saved the return address into $%s,\n    then jumped to the address in $%s (0x%08x).\n"
              (name destinationRegister)
              (name sourceRegister)
              (fromIntegral (before sourceRegister) :: Word32)
              ++ (if op == TOKEN_JALR_HB_OPCODE then hazardBarrier else "")
      Just TOKEN_MFHI_OPCODE ->
        printf "    Move From HI — copied the special HI register into $%s.\n    HI holds the high half of a multiplication, or the remainder of a division.\n" (name destinationRegister)
      Just TOKEN_MFLO_OPCODE ->
        printf "    Move From LO — copied the special LO register into $%s.\n    LO holds the low half of a multiplication, or the quotient of a division.\n" (name destinationRegister)
      Just TOKEN_MULT_OPCODE ->
        printf
          "    Multiply (signed) — computed $%s * $%s as a 64-bit result.\n    The high 32 bits went to HI; the low 32 bits went to LO.\n    Use mfhi / mflo to retrieve them.\n"
          (name sourceRegister)
          (name targetRegister)
      Just TOKEN_DIV_OPCODE ->
        printf "    Divide (signed) — computed $%s / $%s.\n    Quotient went to LO; remainder went to HI.\n" (name sourceRegister) (name targetRegister)
      Just TOKEN_MULTU_OPCODE ->
        printf
          "    Multiply Unsigned — computed $%s * $%s as a 64-bit unsigned result.\n    The high 32 bits went to HI; the low 32 bits went to LO.\n    Use mfhi / mflo to retrieve them. No overflow trap.\n"
          (name sourceRegister)
          (name targetRegister)
      Just TOKEN_DIVU_OPCODE ->
        printf
          "    Divide Unsigned — computed $%s / $%s, treating both operands as unsigned.\n    Quotient went to LO; remainder went to HI.\n"
          (name sourceRegister)
          (name targetRegister)
      Just TOKEN_SYSCALL_OPCODE -> syscallProse
      _ -> "  (no detailed explanation for this opcode yet — see the disassembly above)\n"
    known :: Bool
    known = maybe False (`elem` explained) (opcodeOf i)
    explained :: [Opcode]
    explained =
      [ TOKEN_ADD_OPCODE,
        TOKEN_ADDU_OPCODE,
        TOKEN_SUB_OPCODE,
        TOKEN_SUBU_OPCODE,
        TOKEN_AND_OPCODE,
        TOKEN_OR_OPCODE,
        TOKEN_XOR_OPCODE,
        TOKEN_NOR_OPCODE,
        TOKEN_SLT_OPCODE,
        TOKEN_SLTU_OPCODE,
        TOKEN_MUL_OPCODE,
        TOKEN_ADDI_OPCODE,
        TOKEN_ADDIU_OPCODE,
        TOKEN_ANDI_OPCODE,
        TOKEN_ORI_OPCODE,
        TOKEN_XORI_OPCODE,
        TOKEN_SLTI_OPCODE,
        TOKEN_SLTIU_OPCODE,
        TOKEN_LUI_OPCODE,
        TOKEN_SLL_OPCODE,
        TOKEN_SRL_OPCODE,
        TOKEN_SRA_OPCODE,
        TOKEN_LW_OPCODE,
        TOKEN_LB_OPCODE,
        TOKEN_LBU_OPCODE,
        TOKEN_LH_OPCODE,
        TOKEN_LHU_OPCODE,
        TOKEN_SW_OPCODE,
        TOKEN_SB_OPCODE,
        TOKEN_SH_OPCODE,
        TOKEN_LWL_OPCODE,
        TOKEN_LWR_OPCODE,
        TOKEN_SWL_OPCODE,
        TOKEN_SWR_OPCODE,
        TOKEN_LL_OPCODE,
        TOKEN_SC_OPCODE,
        TOKEN_LWC1_OPCODE,
        TOKEN_LDC1_OPCODE,
        TOKEN_SWC1_OPCODE,
        TOKEN_SDC1_OPCODE,
        TOKEN_BEQ_OPCODE,
        TOKEN_BNE_OPCODE,
        TOKEN_BGEZ_OPCODE,
        TOKEN_BGTZ_OPCODE,
        TOKEN_BLEZ_OPCODE,
        TOKEN_BLTZ_OPCODE,
        TOKEN_J_OPCODE,
        TOKEN_JAL_OPCODE,
        TOKEN_JR_OPCODE,
        TOKEN_JR_HB_OPCODE,
        TOKEN_JALR_OPCODE,
        TOKEN_JALR_HB_OPCODE,
        TOKEN_MFHI_OPCODE,
        TOKEN_MFLO_OPCODE,
        TOKEN_MULT_OPCODE,
        TOKEN_DIV_OPCODE,
        TOKEN_MULTU_OPCODE,
        TOKEN_DIVU_OPCODE,
        TOKEN_SYSCALL_OPCODE
      ]

-- ------------ the encoding diagrams ------------

-- | Bits @high@ down to @low@ of a word, most significant first
-- (C: @write_bits@).
--
-- >>> bits 0x0000000c 5 0
-- "001100"
bits :: Word32 -> Int -> Int -> String
bits value high low = [if testBit value b then '1' else '0' | b <- [high, high - 1 .. low]]

-- | The 32-bit encoding as eight hex digits over their bits
-- (C: @render_hex_binary_table@).
hexBinaryTable :: Word32 -> String
hexBinaryTable encoding =
  "    ┌─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┐\n"
    ++ "    │ hex │"
    ++ concat [printf "  %x  │" ((encoding `shiftR` (28 - 4 * n)) .&. 0xf) | n <- [0 .. 7 :: Int]]
    ++ "\n"
    ++ "    ├─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┤\n"
    ++ "    │ bin │"
    ++ concat [bits encoding (31 - 4 * n) (28 - 4 * n) ++ " │" | n <- [0 .. 7]]
    ++ "\n"
    ++ "    └─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┘\n"

-- | True for the I-type primary opcodes whose immediate is not
-- sign-extended: andi, ori, xori, lui (C: @immediate_not_sign_extended@).
immediateNotSignExtended :: Word32 -> Bool
immediateNotSignExtended primary = primary `elem` [0x0c, 0x0d, 0x0e, 0x0f]

-- | The field box for an instruction's encoding, under the snapshot's PC;
-- "" for an encoding of 0 (C: @explain_write_bit_layout@).
--
-- The lines of box characters left out:
--
-- >>> mapM_ putStrLn (filter (all isAscii) (lines (bitLayout 0x00400000 0x0000000c "syscall")))
--   Bit layout (R-type, encoding 0x0000000c):
--      31    26 25  21 20  16 15  11 10   6 5     0
--       opcode    rs      rt      rd     shamt    funct
--        = 0    = $zero = $zero = $zero   = 0     = 0x0c
--     -> opcode=0x00 (SPECIAL) tells the CPU to look at funct;
--        funct=0x0c selects the `syscall` instruction.
bitLayout :: Word32 -> Word32 -> String -> String
bitLayout programCounter encoding mnemonic
  | encoding == 0 = ""
  | otherwise = utf8 $ case opcode of
      0x00 -> rLayout
      0x1c -> rLayout
      0x1f -> rLayout
      0x02 -> jLayout
      0x03 -> jLayout
      _ -> iLayout
  where
    opcode :: Word32
    opcode = (encoding `shiftR` 26) .&. 0x3f
    field :: Int -> Word32
    field at = (encoding `shiftR` at) .&. 0x1f
    rLayout :: String
    rLayout =
      printf "  Bit layout (R-type, encoding 0x%08x):\n" encoding
        ++ hexBinaryTable encoding
        ++ printf
          ( "     31    26 25  21 20  16 15  11 10   6 5     0\n"
              ++ "    ┌────────┬───────┬───────┬───────┬───────┬────────┐\n"
              ++ "    │ %s │ %s │ %s │ %s │ %s │ %s │\n"
              ++ "    └────────┴───────┴───────┴───────┴───────┴────────┘\n"
              ++ "      opcode    rs      rt      rd     shamt    funct\n"
              ++ "       = %-2d   = $%-4s = $%-4s = $%-4s   = %-2d    = 0x%02x\n"
              ++ "    -> opcode=0x%02x (%s) tells the CPU to look at funct;\n"
              ++ "       funct=0x%02x selects the `%s` instruction.\n"
          )
          (bits encoding 31 26)
          (bits encoding 25 21)
          (bits encoding 20 16)
          (bits encoding 15 11)
          (bits encoding 10 6)
          (bits encoding 5 0)
          opcode
          (registerName (fromIntegral (field 21)))
          (registerName (fromIntegral (field 16)))
          (registerName (fromIntegral (field 11)))
          (field 6)
          (encoding .&. 0x3f)
          opcode
          (groupName opcode)
          (encoding .&. 0x3f)
          mnemonic
    iLayout :: String
    iLayout =
      let unsignedImmediate :: Bool
          unsignedImmediate = immediateNotSignExtended opcode
       in printf "  Bit layout (I-type, encoding 0x%08x):\n" encoding
            ++ hexBinaryTable encoding
            ++ printf
              ( "     31    26 25  21 20  16 15                 0\n"
                  ++ "    ┌────────┬───────┬───────┬──────────────────┐\n"
                  ++ "    │ %s │ %s │ %s │ %s │\n"
                  ++ "    └────────┴───────┴───────┴──────────────────┘\n"
                  ++ "      opcode    rs      rt        immediate (16-bit)\n"
                  ++ "      = 0x%02x  = $%-4s = $%-4s   = %d  (%s) / 0x%04x\n"
                  ++ "    -> opcode=0x%02x selects the `%s` instruction.\n"
              )
              (bits encoding 31 26)
              (bits encoding 25 21)
              (bits encoding 20 16)
              (bits encoding 15 0)
              opcode
              (registerName (fromIntegral (field 21)))
              (registerName (fromIntegral (field 16)))
              (immediateValue unsignedImmediate encoding)
              (if unsignedImmediate then "unsigned" else "signed" :: String)
              (encoding .&. 0xffff)
              opcode
              mnemonic
    jLayout :: String
    jLayout =
      let target :: Word32
          target = encoding .&. 0x03ffffff
       in printf "  Bit layout (J-type, encoding 0x%08x):\n" encoding
            ++ hexBinaryTable encoding
            ++ printf
              ( "     31    26 25                          0\n"
                  ++ "    ┌────────┬────────────────────────────┐\n"
                  ++ "    │ %s │ %s │\n"
                  ++ "    └────────┴────────────────────────────┘\n"
                  ++ "      opcode         target (26-bit word index)\n"
                  ++ "      = 0x%02x  = 0x%07x  ->  jump addr = (PC[31:28] | target<<2) = 0x%08x\n"
                  ++ "    -> opcode=0x%02x selects the `%s` instruction.\n"
              )
              (bits encoding 31 26)
              (bits encoding 25 0)
              opcode
              target
              ((programCounter .&. 0xf0000000) .|. (target `shiftL` 2))
              opcode
              mnemonic

-- | The name of an R-type group by its primary opcode.
groupName :: Word32 -> String
groupName opcode = case opcode of
  0x00 -> "SPECIAL"
  0x1c -> "SPECIAL2"
  0x1f -> "SPECIAL3"
  _ -> "?"

-- | The 16-bit immediate, zero- or sign-extended.
immediateValue :: Bool -> Word32 -> Int
immediateValue unsignedImmediate encoding
  | unsignedImmediate = fromIntegral (fromIntegral encoding :: Word16)
  | otherwise = fromIntegral (fromIntegral encoding :: Int16)

-- | The SPECIAL group's funct table (C: @special_function_field_to_name@).
specialFunctionName :: Word32 -> Maybe String
specialFunctionName funct = lookup funct table
  where
    table :: [(Word32, String)]
    table =
      [ (0x00, "sll"),
        (0x02, "srl"),
        (0x03, "sra"),
        (0x04, "sllv"),
        (0x06, "srlv"),
        (0x07, "srav"),
        (0x08, "jr"),
        (0x09, "jalr"),
        (0x0a, "movz"),
        (0x0b, "movn"),
        (0x0c, "syscall"),
        (0x0d, "break"),
        (0x10, "mfhi"),
        (0x11, "mthi"),
        (0x12, "mflo"),
        (0x13, "mtlo"),
        (0x18, "mult"),
        (0x19, "multu"),
        (0x1a, "div"),
        (0x1b, "divu"),
        (0x20, "add"),
        (0x21, "addu"),
        (0x22, "sub"),
        (0x23, "subu"),
        (0x24, "and"),
        (0x25, "or"),
        (0x26, "xor"),
        (0x27, "nor"),
        (0x2a, "slt"),
        (0x2b, "sltu")
      ]

-- | The layout an instruction's encoding has (C: @explain_format@).
data Format
  = -- | registers only
    FormatR
  | -- | a 16-bit constant
    FormatI
  | -- | a jump target
    FormatJ
  deriving (Eq, Show)

-- | An encoding's layout and what each register field does in it, "" when
-- there is nothing to say; Nothing for a nop, which has no drawing
-- (C: @explain_field_roles@).
--
-- >>> fieldRoles 0x27bdfff8
-- Just (FormatI,"rs ($sp) is read, and rt ($sp) is the destination.")
fieldRoles :: Word32 -> Maybe (Format, String)
fieldRoles encoding
  | encoding == 0 = Nothing
  | opcode `elem` [0x00, 0x1c, 0x1f] = Just (FormatR, named registerRoles)
  | opcode `elem` [0x02, 0x03] = Just (FormatJ, "")
  | otherwise = Just (FormatI, named immediateRoles)
  where
    opcode :: Word32
    opcode = (encoding `shiftR` 26) .&. 0x3f
    function :: Word32
    function = encoding .&. 0x3f
    field :: Int -> Int
    field at = fromIntegral ((encoding `shiftR` at) .&. 0x1f)
    named :: String -> String
    named text = substituteFieldRegisters text (field 21) (field 16) (field 11)
    registerRoles :: String
    registerRoles
      | opcode == 0x1c = special2Roles
      | opcode == 0x00 = specialRoles
      | otherwise = ""
    specialRoles :: String
    specialRoles
      -- sll, srl, sra; a 1 in rs makes srl a rotate
      | function `elem` [0x00, 0x02, 0x03] = if field 21 == 0 then "rt ($rt) is read, rd ($rd) is the destination, and shamt is how many places to shift. rs is not used." else "rt ($rt) is read, rd ($rd) is the destination, and shamt is how many places to rotate."
      -- sllv, srlv, srav
      | function `elem` [0x04, 0x06, 0x07] = "rt ($rt) is the value to shift, rs ($rs) is how many places, and rd ($rd) is the destination."
      -- jr
      | function `elem` [0x08] = "rs ($rs) holds the address to jump to. rt and rd are not used."
      -- jalr
      | function `elem` [0x09] = "rs ($rs) holds the address to jump to, and rd ($rd) receives the return address."
      -- syscall, break, sync
      | function `elem` [0x0c, 0x0d, 0x0f] = "rs, rt and rd are not used: this instruction names no register."
      -- mfhi, mflo
      | function `elem` [0x10, 0x12] = "rd ($rd) is the destination. rs and rt are not used."
      -- mthi, mtlo
      | function `elem` [0x11, 0x13] = "rs ($rs) is read. rt and rd are not used."
      -- mult, multu, div, divu
      | function `elem` [0x18, 0x19, 0x1a, 0x1b] = "rs ($rs) and rt ($rt) are read. rd is not used: the result goes to HI and LO."
      -- movz, movn, add to nor, slt, sltu
      | function `elem` [0x0a, 0x0b, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2a, 0x2b] = "rs ($rs) and rt ($rt) are read, and rd ($rd) is the destination."
      -- the register traps, tge to tne
      | function `elem` [0x30, 0x31, 0x32, 0x33, 0x34, 0x36] = "rs ($rs) and rt ($rt) are compared. rd is not used."
      | otherwise = ""
    special2Roles :: String
    special2Roles
      -- mul
      | function `elem` [0x02] = "rs ($rs) and rt ($rt) are read, and rd ($rd) is the destination."
      -- madd, maddu, msub, msubu
      | function `elem` [0x00, 0x01, 0x04, 0x05] = "rs ($rs) and rt ($rt) are read. rd is not used: the result goes to HI and LO."
      -- clz, clo
      | function `elem` [0x20, 0x21] = "rs ($rs) is read, and rd ($rd) is the destination."
      | otherwise = ""
    immediateRoles :: String
    immediateRoles
      -- REGIMM: a branch, or with bit 3 of rt set a trap
      | opcode == 0x01 =
          if field 16 .&. 0x08 == 0
            then "rs ($rs) is compared with 0. rt does not name a register here: it says which branch this is."
            else "rs ($rs) is compared with the immediate. rt does not name a register here: it says which trap this is."
      -- beq, bne, beql, bnel
      | opcode `elem` [0x04, 0x05, 0x14, 0x15] = "rs ($rs) and rt ($rt) are compared, so both are read. The immediate is the distance to the label, in instructions."
      -- blez, bgtz, blezl, bgtzl
      | opcode `elem` [0x06, 0x07, 0x16, 0x17] = "rs ($rs) is compared with 0. rt is not used. The immediate is the distance to the label, in instructions."
      -- addi to xori
      | opcode `elem` [0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e] = "rs ($rs) is read, and rt ($rt) is the destination."
      -- lui
      | opcode `elem` [0x0f] = "rt ($rt) is the destination. rs is not used."
      -- the coprocessors
      | opcode `elem` [0x10, 0x11, 0x12] = "rs does not name a register here: it says which coprocessor operation this is."
      -- lb to lwr, ll
      | opcode `elem` [0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x30] = "rs ($rs) holds the base address, and rt ($rt) is the destination: the register loaded."
      -- sb to swr
      | opcode `elem` [0x28, 0x29, 0x2a, 0x2b, 0x2e] = "rs ($rs) holds the base address, and rt ($rt) is read: the register stored."
      -- sc
      | opcode `elem` [0x38] = "rs ($rs) holds the base address. rt ($rt) is stored, then receives 1 or 0 for whether the store happened."
      -- lwc1, ldc1
      | opcode `elem` [0x31, 0x35] = "rs ($rs) holds the base address. rt is the number of a floating-point register here: the one loaded."
      -- swc1, sdc1
      | opcode `elem` [0x39, 0x3d] = "rs ($rs) holds the base address. rt is the number of a floating-point register here: the one stored."
      | otherwise = ""

-- | The REGIMM group's rt table
-- (C: @register_immediate_target_register_to_name@).
registerImmediateName :: Word32 -> Maybe String
registerImmediateName rt = lookup rt [(0x00, "bltz"), (0x01, "bgez"), (0x10, "bltzal"), (0x11, "bgezal")]

-- | The decode frames for an encoding, under the snapshot's PC, with
-- branches delayed or not; "" for an encoding of 0
-- (C: @explain_write_decoding_steps@).
decodingSteps :: Word32 -> Bool -> Word32 -> String -> String
decodingSteps programCounter delayed encoding mnemonic
  | encoding == 0 = ""
  | otherwise =
      utf8 $
        printf "  Decoding 0x%08x step by step:\n" encoding
          ++ hexBinaryTable encoding
          ++ "\n"
          ++ frames
  where
    opcode :: Word32
    opcode = (encoding `shiftR` 26) .&. 0x3f
    sourceRegister :: Word32
    sourceRegister = (encoding `shiftR` 21) .&. 0x1f
    targetRegister :: Word32
    targetRegister = (encoding `shiftR` 16) .&. 0x1f
    destinationRegister :: Word32
    destinationRegister = (encoding `shiftR` 11) .&. 0x1f
    shiftAmount :: Word32
    shiftAmount = (encoding `shiftR` 6) .&. 0x1f
    functionField :: Word32
    functionField = encoding .&. 0x3f
    name :: Word32 -> String
    name = registerName . fromIntegral
    unknown5 :: String
    unknown5 = "  ?  "
    unknown6 :: String
    unknown6 = "  ?   "
    unknown16 :: String
    unknown16 = "       ?        "
    unknown26 :: String
    unknown26 = "            ?             "
    joined :: [String] -> String
    joined = foldr1 (\a b -> a ++ "\n" ++ b)
    frames :: String
    frames = case opcode of
      0x00 -> joined (map (rStep "SPECIAL") [1, 2, 3])
      0x1c -> joined (map (rStep "SPECIAL2") [1, 2, 3])
      0x1f -> joined (map (rStep "SPECIAL3") [1, 2, 3])
      0x01 -> joined (map registerImmediateStep [1, 2, 3])
      0x02 -> joined (map jStep [1, 2])
      0x03 -> joined (map jStep [1, 2])
      _ -> joined (map iStep [1, 2])
    pick :: Bool -> String -> String -> String
    pick known shown hidden = if known then shown else hidden
    rStep :: String -> Int -> String
    rStep group step =
      ( case step of
          1 -> "  Step 1 — start with the opcode.\n"
          2 -> "  Step 2 — read funct (bits [5:0]).\n"
          _ -> "  Step 3 — read the remaining R-type fields.\n"
      )
        ++ printf
          "  ┌────────┬───────┬───────┬───────┬───────┬────────┐\n  │ %s │ %s │ %s │ %s │ %s │ %s │\n  └────────┴───────┴───────┴───────┴───────┴────────┘\n"
          (bits encoding 31 26)
          (pick (step >= 3) (bits encoding 25 21) unknown5)
          (pick (step >= 3) (bits encoding 20 16) unknown5)
          (pick (step >= 3) (bits encoding 15 11) unknown5)
          (pick (step >= 3) (bits encoding 10 6) unknown5)
          (pick (step >= 2) (bits encoding 5 0) unknown6)
        ++ printf
          "   opcode    %-7s %-7s %-7s %-7s %s\n"
          (pick (step >= 3) "rs" "?")
          (pick (step >= 3) "rt" "?")
          (pick (step >= 3) "rd" "?")
          (pick (step >= 3) "shamt" "?")
          (pick (step >= 2) "funct" "?")
        ++ ( case step of
               1 -> printf "   = 0x%02x\n" opcode
               2 -> printf "   = 0x%02x                                       = 0x%02x\n" opcode functionField
               _ ->
                 printf
                   "   = 0x%02x    = $%-5s = $%-5s = $%-5s = %-5d = 0x%02x\n"
                   opcode
                   (name sourceRegister)
                   (name targetRegister)
                   (name destinationRegister)
                   shiftAmount
                   functionField
                   ++ ( if mnemonic `elem` ["sll", "srl", "sra"]
                          then ""
                          else printf "                                     (unused for %s)\n" mnemonic
                      )
           )
        ++ ( case step of
               1 ->
                 printf
                   "  Opcode 0x%02x is the %s group. The CPU can't decide the\n  operation from the opcode alone — read the funct field next.\n"
                   opcode
                   group
               2 ->
                 let fileName :: String
                     fileName = case specialFunctionName functionField of
                       Just n | opcode == 0x00 -> n
                       _ -> mnemonic
                  in printf
                       "  In the %s table, funct=0x%02x is `%s`. Now we know\n  this is R-type %s, so the remaining fields are rs, rt, rd,\n  shamt — read them in turn.\n"
                       group
                       functionField
                       fileName
                       fileName
               _ -> ""
           )
    iStep :: Int -> String
    iStep step =
      let unsignedImmediate :: Bool
          unsignedImmediate = immediateNotSignExtended opcode
       in ( case step of
              1 -> "  Step 1 — start with the opcode.\n"
              _ -> "  Step 2 — read the remaining I-type fields.\n"
          )
            ++ printf
              "  ┌────────┬───────┬───────┬──────────────────┐\n  │ %s │ %s │ %s │ %s │\n  └────────┴───────┴───────┴──────────────────┘\n"
              (bits encoding 31 26)
              (pick (step >= 2) (bits encoding 25 21) unknown5)
              (pick (step >= 2) (bits encoding 20 16) unknown5)
              (pick (step >= 2) (bits encoding 15 0) unknown16)
            ++ printf
              "   opcode    %-7s %-7s %s\n"
              (pick (step >= 2) "rs" "?")
              (pick (step >= 2) "rt" "?")
              (pick (step >= 2) (if unsignedImmediate then "imm (16-bit, unsigned)" else "imm (16-bit, signed)") "?")
            ++ ( case step of
                   1 ->
                     printf "   = 0x%02x\n" opcode
                       ++ printf
                         "  Opcode 0x%02x in the primary table is `%s`. This is an\n  I-type instruction; the rest of the word is rs, rt, and\n  a 16-bit %s immediate.\n"
                         opcode
                         mnemonic
                         (if unsignedImmediate then "unsigned" else "signed" :: String)
                   _ ->
                     printf
                       "   = 0x%02x    = $%-5s = $%-5s = %d  (0x%04x)\n"
                       opcode
                       (name sourceRegister)
                       (name targetRegister)
                       (immediateValue unsignedImmediate encoding)
                       (encoding .&. 0xffff)
               )
    jStep :: Int -> String
    jStep step =
      let target :: Word32
          target = encoding .&. 0x03ffffff
       in ( case step of
              1 -> "  Step 1 — start with the opcode.\n"
              _ -> "  Step 2 — read the target field.\n"
          )
            ++ printf
              "  ┌────────┬────────────────────────────┐\n  │ %s │ %s │\n  └────────┴────────────────────────────┘\n"
              (bits encoding 31 26)
              (pick (step >= 2) (bits encoding 25 0) unknown26)
            ++ printf "   opcode    %s\n" (pick (step >= 2) "target (26-bit word index)" "?")
            ++ ( case step of
                   1 ->
                     printf "   = 0x%02x\n" opcode
                       ++ printf "  Opcode 0x%02x in the primary table is `%s`. J-type —\n  one big target field below.\n" opcode mnemonic
                   _ ->
                     printf
                       "   = 0x%02x    = 0x%07x\n             -> actual address = (PC[31:28] | target<<2)\n                                = 0x%08x\n"
                       opcode
                       target
                       ((programCounter .&. 0xf0000000) .|. (target `shiftL` 2))
               )
    registerImmediateStep :: Int -> String
    registerImmediateStep step =
      let selector :: String
          selector = fromMaybe mnemonic (registerImmediateName targetRegister)
       in ( case step of
              1 -> "  Step 1 — start with the opcode.\n"
              2 -> "  Step 2 — read rt-as-selector (bits [20:16]).\n"
              _ -> "  Step 3 — read the rs and offset fields.\n"
          )
            ++ printf
              "  ┌────────┬───────┬───────┬──────────────────┐\n  │ %s │ %s │ %s │ %s │\n  └────────┴───────┴───────┴──────────────────┘\n"
              (bits encoding 31 26)
              (pick (step >= 3) (bits encoding 25 21) unknown5)
              (pick (step >= 2) (bits encoding 20 16) unknown5)
              (pick (step >= 3) (bits encoding 15 0) unknown16)
            ++ printf
              "   opcode    %-7s %-7s %s\n"
              (pick (step >= 3) "rs" "?")
              (pick (step >= 2) "rt-sel" "?")
              (pick (step >= 3) "offset (signed)" "?")
            ++ ( case step of
                   1 ->
                     printf "   = 0x%02x\n" opcode
                       ++ printf "  Opcode 0x%02x is the REGIMM group. Like SPECIAL, but the\n  selector is in the rt field — not funct. Read rt next.\n" opcode
                   2 ->
                     printf "   = 0x%02x            = %s\n" opcode selector
                       ++ printf
                         "  In the REGIMM table, rt=0x%02x is `%s`. This is I-type\n  with a register tested against zero and a 16-bit branch\n  displacement.\n"
                         targetRegister
                         selector
                   _ ->
                     printf
                       "   = 0x%02x    = $%-5s = %-6s = %d  (target = %s + (offset<<2))\n"
                       opcode
                       (name sourceRegister)
                       selector
                       (immediateValue False encoding)
                       (if delayed then "PC+4" else "PC" :: String)
               )

-- ------------ categories, modifiers and pseudo-instructions ------------

-- | An instruction's category, by its opcode (C: @lookup_classification@):
-- the category's index (0 arithmetic ... 7 system), and the modifiers'
-- indexes, in order.
classification :: Instruction -> Maybe (Int, [Int])
classification i = case instructionExpansionOf i of
  Just "nop" -> Nothing
  Just from
    | from `elem` ["li", "la"] && (opcodeOf i == Just TOKEN_LUI_OPCODE || opcodeOf i == Just TOKEN_ORI_OPCODE) -> Just (constant, [])
  _ -> opcodeOf i >>= byOpcode
  where
    arithmetic, logical, dataTransfer, conditionalBranch, unconditionalJump, comparison, constant, system :: Int
    arithmetic = 0
    logical = 1
    dataTransfer = 2
    conditionalBranch = 3
    unconditionalJump = 4
    comparison = 5
    constant = 6
    system = 7
    unsignedArithmetic, zeroExtend, unsignedCompare, immediate, variableShift, andLink, likely, word, halfword, byte :: Int
    unsignedArithmetic = 0
    zeroExtend = 1
    unsignedCompare = 2
    immediate = 3
    variableShift = 4
    andLink = 5
    likely = 6
    word = 7
    halfword = 8
    byte = 9
    byOpcode :: Opcode -> Maybe (Int, [Int])
    byOpcode op
      | op `elem` [TOKEN_ADD_OPCODE, TOKEN_SUB_OPCODE, TOKEN_MUL_OPCODE, TOKEN_MULT_OPCODE, TOKEN_DIV_OPCODE, TOKEN_MFHI_OPCODE, TOKEN_MFLO_OPCODE] = Just (arithmetic, [])
      | op `elem` [TOKEN_ADDU_OPCODE, TOKEN_SUBU_OPCODE, TOKEN_MULTU_OPCODE, TOKEN_DIVU_OPCODE] = Just (arithmetic, [unsignedArithmetic])
      | op == TOKEN_ADDI_OPCODE = Just (arithmetic, [immediate])
      | op == TOKEN_ADDIU_OPCODE = Just (arithmetic, [immediate, unsignedArithmetic])
      | op `elem` [TOKEN_AND_OPCODE, TOKEN_OR_OPCODE, TOKEN_XOR_OPCODE, TOKEN_NOR_OPCODE, TOKEN_SLL_OPCODE, TOKEN_SRL_OPCODE, TOKEN_SRA_OPCODE] = Just (logical, [])
      | op `elem` [TOKEN_ANDI_OPCODE, TOKEN_ORI_OPCODE, TOKEN_XORI_OPCODE] = Just (logical, [immediate])
      | op `elem` [TOKEN_SLLV_OPCODE, TOKEN_SRLV_OPCODE, TOKEN_SRAV_OPCODE] = Just (logical, [variableShift])
      | op == TOKEN_LW_OPCODE = Just (dataTransfer, [word])
      | op == TOKEN_LH_OPCODE = Just (dataTransfer, [halfword])
      | op == TOKEN_LHU_OPCODE = Just (dataTransfer, [halfword, zeroExtend])
      | op == TOKEN_LB_OPCODE = Just (dataTransfer, [byte])
      | op == TOKEN_LBU_OPCODE = Just (dataTransfer, [byte, zeroExtend])
      | op == TOKEN_SW_OPCODE = Just (dataTransfer, [word])
      | op == TOKEN_SH_OPCODE = Just (dataTransfer, [halfword])
      | op == TOKEN_SB_OPCODE = Just (dataTransfer, [byte])
      | op == TOKEN_LUI_OPCODE = Just (constant, [])
      | op `elem` [TOKEN_BEQ_OPCODE, TOKEN_BNE_OPCODE, TOKEN_BGEZ_OPCODE, TOKEN_BGTZ_OPCODE, TOKEN_BLEZ_OPCODE, TOKEN_BLTZ_OPCODE] = Just (conditionalBranch, [])
      | op == TOKEN_SLT_OPCODE = Just (comparison, [])
      | op == TOKEN_SLTU_OPCODE = Just (comparison, [unsignedCompare])
      | op == TOKEN_SLTI_OPCODE = Just (comparison, [immediate])
      | op == TOKEN_SLTIU_OPCODE = Just (comparison, [immediate, unsignedCompare])
      | op `elem` [TOKEN_BGEZAL_OPCODE, TOKEN_BLTZAL_OPCODE] = Just (conditionalBranch, [andLink])
      | op `elem` [TOKEN_BEQL_OPCODE, TOKEN_BNEL_OPCODE, TOKEN_BGEZL_OPCODE, TOKEN_BGTZL_OPCODE, TOKEN_BLEZL_OPCODE, TOKEN_BLTZL_OPCODE] = Just (conditionalBranch, [likely])
      | op `elem` [TOKEN_BGEZALL_OPCODE, TOKEN_BLTZALL_OPCODE] = Just (conditionalBranch, [andLink, likely])
      | op `elem` [TOKEN_J_OPCODE, TOKEN_JR_OPCODE, TOKEN_JR_HB_OPCODE] = Just (unconditionalJump, [])
      | op `elem` [TOKEN_JAL_OPCODE, TOKEN_JALR_OPCODE, TOKEN_JALR_HB_OPCODE] = Just (unconditionalJump, [andLink])
      | op == TOKEN_SYSCALL_OPCODE = Just (system, [])
      | otherwise = Nothing

-- | The categories' names and descriptions (C: @category_names@ and
-- @category_descriptions@).
categories :: [(String, String)]
categories =
  [ ("Arithmetic", "Integer math on registers. (COD §2.2.)"),
    ("Logical", "Bitwise operations and shifts. (COD §2.6.)"),
    ("Data transfer", "Move data between registers and memory.  MIPS is\n    load/store — math never operates on memory directly.\n    (COD §2.3, §2.9.)"),
    ("Conditional branch", "Test a condition; if true, transfer PC to a labeled target.\n    (COD §2.7.)"),
    ("Unconditional jump", "Transfer PC unconditionally — no condition test. (COD §2.8.)"),
    ("Comparison", "Compare two values and set a register to 1 or 0; a following\n    beq/bne branches on the result. (COD §2.7.)"),
    ("Constant", "Build a constant in a register, with no memory access: `lui`\n    sets the upper 16 bits, `ori` the lower 16. (COD §2.10.)"),
    ("System / coprocessor", "Operating-system services and miscellaneous control.")
  ]

-- | The letter modifiers and their descriptions (C: @modifier_letters@
-- and @modifier_descriptions@), by the modifier indexes of
-- 'classification'.
modifiers :: [(String, String)]
modifiers =
  [ ("`u`", "no overflow trap: the `u` form wraps around on overflow,\n          where the plain (no-`u`) form traps.  Despite the\n          name the operands are not treated as unsigned."),
    ("`u`", "unsigned: zero-extend the loaded value to 32 bits. The\n          plain (no-`u`) load sign-extends instead."),
    ("`u`", "unsigned: compare the operands as unsigned numbers.  The\n          plain (no-`u`) form compares them as signed."),
    ("`i`", "immediate form: one operand is a 16-bit constant baked\n          into the instruction word, not a register. Lets\n          small constants be supplied without a separate\n          load."),
    ("`v`", "variable shift: the shift count comes from a register\n          (rs), not the 5-bit `shamt` field. Allows the\n          count to be computed at runtime."),
    ("`al`", "and link: save the return address (PC+4, or PC+8 with\n          delayed branches) into $ra. Turns the\n          branch/jump into a subroutine call."),
    ("`l`", "likely: if the branch is not taken, the instruction in the\n          delay slot is NOT executed (\"nullified\").  The\n          plain (no-`l`) branch always executes the delay\n          slot regardless of the branch outcome.  Used by\n          compilers to fill the delay slot more aggressively."),
    ("`w`", "word width: the load/store transfers 32 bits — one full\n          register's worth.  MIPS is word-aligned, so the\n          effective address must be a multiple of 4."),
    ("`h`", "halfword width: the load/store transfers 16 bits.  The\n          effective address must be a multiple of 2."),
    ("`b`", "byte width: the load/store transfers 8 bits — the smallest\n          addressable unit on MIPS.  No alignment\n          requirement.")
  ]

-- | The instruction's category and its description, UTF-8 encoded
-- (C: @explain_category@).
--
-- >>> fmap fst (instructionCategory (emptyInstruction (opcodeToken TOKEN_ADDIU_OPCODE)))
-- Just "Arithmetic"
instructionCategory :: Instruction -> Maybe (String, String)
instructionCategory i = do
  (category, _) :: (Int, [Int]) <- classification i
  pure (both utf8 (categories !! category))

-- | The mnemonic's letter modifiers and their descriptions, UTF-8 encoded
-- (C: @explain_modifiers@).
--
-- >>> map fst (instructionModifiers (emptyInstruction (opcodeToken TOKEN_ADDIU_OPCODE)))
-- ["`i`","`u`"]
instructionModifiers :: Instruction -> [(String, String)]
instructionModifiers i = case classification i of
  Just (_, indexes) -> [both utf8 (modifiers !! index) | index <- indexes]
  Nothing -> []

-- | A function applied to both halves of a pair.
--
-- >>> both length ("ab", "c")
-- (2,1)
both :: (a -> b) -> (a, a) -> (b, b)
both f (x, y) = (f x, f y)

-- | The description of a pseudo-instruction, UTF-8 encoded
-- (C: @explain_pseudo_description@).
--
-- >>> fmap (take 13) (pseudoDescription "li")
-- Just "Load Immediat"
-- >>> pseudoDescription "add"
-- Nothing
pseudoDescription :: String -> Maybe String
pseudoDescription name = utf8 <$> lookup name pseudoOperations

-- | What each pseudo-instruction means (C: @pseudo_ops@).
pseudoOperations :: [(String, String)]
pseudoOperations =
  [ ("abs", "Absolute Value — set $rd to |$rs|. Multi-instruction expansion using\n    arithmetic-shift / xor / sub to avoid a conditional branch."),
    ("b", "Branch — unconditional jump to a label. Encoded as `bgez $0, label`\n    ($0 is never negative, so the branch is always taken)."),
    ("bal", "Branch-and-Link — unconditional call to a label, saving the return\n    address in $ra. Encoded as `bgezal $0, label`."),
    ("beqz", "Branch if Equal to Zero — branch if $rs == 0. Encoded as\n    `beq $rs, $0, label`."),
    ("bnez", "Branch if Not Equal to Zero — branch if $rs != 0. Encoded as\n    `bne $rs, $0, label`."),
    ("bge", "Branch if Greater or Equal (signed) — branch if $rs >= $rt. Expands\n    to `slt $at, $rs, $rt` + `beq $at, $0, label` (with an immediate,\n    `slti $at, $rs, imm` + `beq`)."),
    ("bgeu", "Branch if Greater or Equal (unsigned) — branch if $rs >= $rt unsigned.\n    Expands to `sltu $at, $rs, $rt` + `beq $at, $0, label`."),
    ("bgt", "Branch if Greater Than (signed) — branch if $rs > $rt. Expands to\n    `slt $at, $rt, $rs` + `bne $at, $0, label` (with an immediate,\n    `slti $at, $rs, imm+1` + `beq $at, $0, label`)."),
    ("bgtu", "Branch if Greater Than (unsigned) — branch if $rs > $rt unsigned.\n    Expands to `sltu $at, $rt, $rs` + `bne $at, $0, label`."),
    ("ble", "Branch if Less or Equal (signed) — branch if $rs <= $rt. Expands to\n    `slt $at, $rt, $rs` + `beq $at, $0, label` (with an immediate,\n    `slti $at, $rs, imm+1` + `bne $at, $0, label`)."),
    ("bleu", "Branch if Less or Equal (unsigned) — branch if $rs <= $rt unsigned.\n    Expands to `sltu $at, $rt, $rs` + `beq $at, $0, label`."),
    ("blt", "Branch if Less Than (signed) — branch if $rs < $rt. Expands to\n    `slt $at, $rs, $rt` + `bne $at, $0, label` (with an immediate,\n    `slti $at, $rs, imm` + `bne`)."),
    ("bltu", "Branch if Less Than (unsigned) — branch if $rs < $rt unsigned.\n    Expands to `sltu $at, $rs, $rt` + `bne $at, $0, label`."),
    ("la", "Load Address — set $rd to the 32-bit address of a label. Expands to\n    `lui $rd, hi(addr)` + `ori $rd, $rd, lo(addr)`, or just the `lui`\n    when the low 16 bits are 0; `la $rd, N($rs)` is `addi $rd, $rs, N`."),
    ("ld", "Load Doubleword — load 64 bits into a register pair. Expands to two\n    `lw` instructions covering offsets 0 and 4."),
    ("li", "Load Immediate — set $rd to a 32-bit constant. One that fits in 16\n    unsigned bits is one `ori $rd, $0, imm`; any other expands to `lui`\n    + `ori`, or just the `lui` when the low 16 bits are 0."),
    ("move", "Move — copy $rs into $rd. Encoded as `addu $rd, $0, $rs` (adding $zero\n    is the simplest way to copy a register)."),
    ("mulo", "Multiply with Overflow check — signed multiply that traps on overflow.\n    Expands to `mult` plus an overflow check plus `mflo`."),
    ("mulou", "Multiply Unsigned with Overflow check — unsigned variant of `mulo`."),
    ("neg", "Negate (signed; traps on overflow) — set $rd = -$rs. Encoded as\n    `sub $rd, $0, $rs`."),
    ("negu", "Negate Unsigned — set $rd = -$rs with no overflow trap. Encoded as\n    `subu $rd, $0, $rs`."),
    ("nop", "No Operation — do nothing for one cycle. Encoded as `sll $0, $0, 0`\n    (a shift writing to $zero, which is hardwired to 0 and discards\n    the result)."),
    ("not", "Bitwise NOT — set $rd to the one's complement of $rs. Encoded as\n    `nor $rd, $rs, $0` (NOR with $zero is logical NOT)."),
    ("rem", "Signed Remainder — set $rd = $rs % $rt. Expands to a zero-divisor\n    check (`bne` + `break`), then `div $rs, $rt` + `mfhi $rd`."),
    ("remu", "Unsigned Remainder — set $rd = $rs % $rt unsigned. Expands to a\n    zero-divisor check, then `divu $rs, $rt` + `mfhi $rd`."),
    ("rol", "Rotate Left — multi-instruction expansion using sll, srl, and or to\n    rotate the bits of $rs left."),
    ("ror", "Rotate Right — multi-instruction expansion using srl, sll, and or."),
    ("sd", "Store Doubleword — store 64 bits from a register pair. Expands to two\n    `sw` instructions at offsets 0 and 4."),
    ("seq", "Set if Equal — set $rd = ($rs == $rt) ? 1 : 0. Expands to `xor` +\n    `sltiu`."),
    ("sne", "Set if Not Equal — set $rd = ($rs != $rt) ? 1 : 0. Expands to `xor` +\n    `sltu` against $zero."),
    ("sge", "Set if Greater or Equal (signed) — $rd = ($rs >= $rt) ? 1 : 0."),
    ("sgeu", "Set if Greater or Equal (unsigned)."),
    ("sgt", "Set if Greater Than (signed) — $rd = ($rs > $rt) ? 1 : 0."),
    ("sgtu", "Set if Greater Than (unsigned)."),
    ("sle", "Set if Less or Equal (signed) — $rd = ($rs <= $rt) ? 1 : 0."),
    ("sleu", "Set if Less or Equal (unsigned)."),
    ("ulh", "Unaligned Load Halfword (signed) — read 16 bits at a possibly-unaligned\n    address. Expands to byte loads + shifts."),
    ("ulhu", "Unaligned Load Halfword Unsigned — zero-extending variant of `ulh`."),
    ("ulw", "Unaligned Load Word — read 32 bits at a possibly-unaligned address.\n    Expands to `lwl` + `lwr` (or a sequence of byte loads)."),
    ("ush", "Unaligned Store Halfword — write 16 bits at a possibly-unaligned address."),
    ("usw", "Unaligned Store Word — write 32 bits at a possibly-unaligned address.\n    Expands to `swl` + `swr`.")
  ]
