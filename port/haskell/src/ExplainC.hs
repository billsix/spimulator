-- | The teaching mode: an instruction written as C (C: src/explain-c.c).
--
-- The learner knows a little C, so every narrated step shows the
-- instruction as a C statement, with registers as variables.  A statement
-- is a mnemonic and its operands, either parsed from the line the student
-- wrote or rebuilt from a real instruction's fields; 'forms' gives each
-- mnemonic its C shape.  Everything here is pure: the SYMBOL TABLE lookup
-- a rendering needs is passed in as a function.
module ExplainC
  ( registerName,
    parseStatement,
    statementKind,
    renderC,
    renderMemory,
    branchCondition,
    statementTarget,
    classifyOperand,
    parseNumber,
  )
where

import Data.Bits ((.&.))
import Data.Char (isAlphaNum, isAscii, isDigit, isHexDigit, isOctDigit, ord)
import Data.Int (Int32, Int64)
import Data.List (find)
import Data.Word (Word32)
import ExplainTypes
import Registers (registerNames)
import Text.Printf (printf)

-- | The C a mnemonic becomes (C: @c_shape@).
data Shape
  = -- | @d = a OP b;@
    ShapeBinary
  | -- | @d = ~(a | b);@
    ShapeNor
  | -- | @d = (a OP b);@
    ShapeCompare
  | -- | @d = a;@
    ShapeCopy
  | -- | @d = OPa;@
    ShapeUnary
  | -- | @d = abs(a);@
    ShapeAbsolute
  | -- | @d = a << 16;@
    ShapeLoadUpper
  | -- | @d = memory;@
    ShapeLoad
  | -- | @memory = a;@
    ShapeStore
  | -- | @if (a OP b) goto label;@
    ShapeBranchTwo
  | -- | @if (a OP 0) goto label;@
    ShapeBranchZero
  | -- | @goto label;@
    ShapeGoto
  | -- | @label();@
    ShapeCall
  | -- | @return;@ or @goto *a;@
    ShapeJumpRegister
  | -- | @(*a)();@
    ShapeCallRegister
  | -- | @lo = a * b;@
    ShapeMultiply
  | -- | @lo = a / b; hi = a % b;@
    ShapeDivide
  | -- | @d = hi;@
    ShapeFromHighLow
  | -- | @hi = a;@
    ShapeToHighLow
  | -- | @;@
    ShapeNothing
  deriving (Eq)

-- | C's @isspace@ in the C locale: ASCII white space only.
--
-- >>> map isCSpace " \t\160x"
-- [True,True,False,False]
isCSpace :: Char -> Bool
isCSpace c = c `elem` " \t\n\v\f\r"

-- | One row of the mnemonic-to-C table (C: @c_form@).
data Form = Form
  { formMnemonic :: String,
    formOperandCount :: Int,
    formShape :: Shape,
    -- | the C operator, or the hi/lo name
    formOperator :: String,
    -- | a load's or store's C type, or ""
    formType :: String,
    -- | the operands are compared or shifted unsigned
    formUnsigned :: Bool
  }

-- | A row with no operator, type or unsigned flag.
form :: String -> Int -> Shape -> Form
form mnemonic count shape = Form {formMnemonic = mnemonic, formOperandCount = count, formShape = shape, formOperator = "", formType = "", formUnsigned = False}

-- | A row with an operator.
operatorForm :: String -> Int -> Shape -> String -> Form
operatorForm mnemonic count shape operator = (form mnemonic count shape) {formOperator = operator}

-- | A row with an operator, compared or shifted unsigned.
unsignedForm :: String -> Int -> Shape -> String -> Form
unsignedForm mnemonic count shape operator = (operatorForm mnemonic count shape operator) {formUnsigned = True}

-- | A load or store of a C type.
memoryForm :: String -> Shape -> String -> Form
memoryForm mnemonic shape cType = (form mnemonic 2 shape) {formType = cType}

-- | The mnemonic-to-C table, written by hand (C: @forms@).
forms :: [Form]
forms =
  [ operatorForm "add" 3 ShapeBinary "+",
    operatorForm "addu" 3 ShapeBinary "+",
    operatorForm "addi" 3 ShapeBinary "+",
    operatorForm "addiu" 3 ShapeBinary "+",
    operatorForm "sub" 3 ShapeBinary "-",
    operatorForm "subu" 3 ShapeBinary "-",
    operatorForm "and" 3 ShapeBinary "&",
    operatorForm "andi" 3 ShapeBinary "&",
    operatorForm "or" 3 ShapeBinary "|",
    operatorForm "ori" 3 ShapeBinary "|",
    operatorForm "xor" 3 ShapeBinary "^",
    operatorForm "xori" 3 ShapeBinary "^",
    operatorForm "sll" 3 ShapeBinary "<<",
    operatorForm "sllv" 3 ShapeBinary "<<",
    operatorForm "sra" 3 ShapeBinary ">>",
    operatorForm "srav" 3 ShapeBinary ">>",
    unsignedForm "srl" 3 ShapeBinary ">>",
    unsignedForm "srlv" 3 ShapeBinary ">>",
    operatorForm "mul" 3 ShapeBinary "*",
    operatorForm "div" 3 ShapeBinary "/",
    unsignedForm "divu" 3 ShapeBinary "/",
    operatorForm "rem" 3 ShapeBinary "%",
    unsignedForm "remu" 3 ShapeBinary "%",
    form "nor" 3 ShapeNor,
    operatorForm "slt" 3 ShapeCompare "<",
    operatorForm "slti" 3 ShapeCompare "<",
    unsignedForm "sltu" 3 ShapeCompare "<",
    unsignedForm "sltiu" 3 ShapeCompare "<",
    operatorForm "seq" 3 ShapeCompare "==",
    operatorForm "sne" 3 ShapeCompare "!=",
    operatorForm "sge" 3 ShapeCompare ">=",
    unsignedForm "sgeu" 3 ShapeCompare ">=",
    operatorForm "sgt" 3 ShapeCompare ">",
    unsignedForm "sgtu" 3 ShapeCompare ">",
    operatorForm "sle" 3 ShapeCompare "<=",
    unsignedForm "sleu" 3 ShapeCompare "<=",
    form "li" 2 ShapeCopy,
    form "la" 2 ShapeCopy,
    form "move" 2 ShapeCopy,
    operatorForm "neg" 2 ShapeUnary "-",
    operatorForm "negu" 2 ShapeUnary "-",
    operatorForm "not" 2 ShapeUnary "~",
    form "abs" 2 ShapeAbsolute,
    form "lui" 2 ShapeLoadUpper,
    memoryForm "lw" ShapeLoad "int32_t",
    memoryForm "lh" ShapeLoad "int16_t",
    memoryForm "lhu" ShapeLoad "uint16_t",
    memoryForm "lb" ShapeLoad "int8_t",
    memoryForm "lbu" ShapeLoad "uint8_t",
    memoryForm "sw" ShapeStore "int32_t",
    memoryForm "sh" ShapeStore "int16_t",
    memoryForm "sb" ShapeStore "int8_t",
    operatorForm "beq" 3 ShapeBranchTwo "==",
    operatorForm "bne" 3 ShapeBranchTwo "!=",
    operatorForm "blt" 3 ShapeBranchTwo "<",
    unsignedForm "bltu" 3 ShapeBranchTwo "<",
    operatorForm "ble" 3 ShapeBranchTwo "<=",
    unsignedForm "bleu" 3 ShapeBranchTwo "<=",
    operatorForm "bgt" 3 ShapeBranchTwo ">",
    unsignedForm "bgtu" 3 ShapeBranchTwo ">",
    operatorForm "bge" 3 ShapeBranchTwo ">=",
    unsignedForm "bgeu" 3 ShapeBranchTwo ">=",
    operatorForm "beqz" 2 ShapeBranchZero "==",
    operatorForm "bnez" 2 ShapeBranchZero "!=",
    operatorForm "bltz" 2 ShapeBranchZero "<",
    operatorForm "blez" 2 ShapeBranchZero "<=",
    operatorForm "bgtz" 2 ShapeBranchZero ">",
    operatorForm "bgez" 2 ShapeBranchZero ">=",
    form "b" 1 ShapeGoto,
    form "j" 1 ShapeGoto,
    form "jal" 1 ShapeCall,
    form "bal" 1 ShapeCall,
    form "jr" 1 ShapeJumpRegister,
    form "jr.hb" 1 ShapeJumpRegister,
    form "jalr" 1 ShapeCallRegister,
    form "jalr" 2 ShapeCallRegister,
    form "jalr.hb" 1 ShapeCallRegister,
    form "jalr.hb" 2 ShapeCallRegister,
    form "mult" 2 ShapeMultiply,
    unsignedForm "multu" 2 ShapeMultiply "",
    form "div" 2 ShapeDivide,
    unsignedForm "divu" 2 ShapeDivide "",
    operatorForm "mfhi" 1 ShapeFromHighLow "hi",
    operatorForm "mflo" 1 ShapeFromHighLow "lo",
    operatorForm "mthi" 1 ShapeToHighLow "hi",
    operatorForm "mtlo" 1 ShapeToHighLow "lo",
    form "nop" 0 ShapeNothing
  ]

-- | The row for a statement's mnemonic and operand count (C: @find_form@).
findForm :: Statement -> Maybe Form
findForm statement = find (\f -> formOperandCount f == statementCount statement && formMnemonic f == statementMnemonic statement) forms

-- | The @$@-less name of an integer register, @zero@ for register 0
-- (C: @explain_register_name@).
--
-- >>> map registerName [0, 2, 31]
-- ["zero","v0","ra"]
registerName :: Int -> String
registerName 0 = "zero"
registerName n = registerNames !! n

-- | The number of the integer register a name (without its @$@) names, or
-- -1 (C: @register_number_of@).
--
-- >>> map registerNumberOf ["8", "t0", "zero", "s8", "fp", "f2", "32"]
-- [8,8,0,30,30,-1,-1]
registerNumberOf :: String -> Int
registerNumberOf name = case name of
  c : _ | isDigit c -> if all isDigit name && value < 32 then fromInteger value else -1
  "zero" -> 0
  "s8" -> 30
  _ -> maybe (-1) fst (find ((== name) . snd) (zip [0 ..] registerNames))
  where
    value :: Integer
    value = read (takeWhile isDigit name)

-- | C's @strtoll(token, &end, 0)@ that must use the whole token: the value,
-- or Nothing when anything is left over.  Out-of-range values clamp as
-- glibc's do.
--
-- >>> map strtollWhole ["10", "-8", "0x1f", "017", "0x", "", "9a"]
-- [Just 10,Just (-8),Just 31,Just 15,Nothing,Nothing,Nothing]
strtollWhole :: String -> Maybe Integer
strtollWhole token0 = case unsigned of
  Just (magnitude, []) -> Just (clamp (sign * magnitude))
  _ -> Nothing
  where
    token :: String
    token = dropWhile isCSpace token0
    sign :: Integer
    sign = if take 1 token == "-" then -1 else 1
    body :: String
    body = if take 1 token `elem` ["-", "+"] then drop 1 token else token
    unsigned :: Maybe (Integer, String)
    unsigned = case body of
      '0' : x : h : rest | x `elem` "xX" && isHexDigit h -> Just (digits 16 isHexDigit (h : rest))
      '0' : rest -> Just (digits 8 isOctDigit ('0' : rest))
      c : _ | isDigit c -> Just (digits 10 isDigit body)
      _ -> Nothing
    digits :: Integer -> (Char -> Bool) -> String -> (Integer, String)
    digits base ok string =
      (foldl (\acc c -> acc * base + toInteger (digitValue c)) 0 (takeWhile ok string), dropWhile ok string)
    digitValue :: Char -> Int
    digitValue c
      | isDigit c = ord c - ord '0'
      | c >= 'a' = ord c - ord 'a' + 10
      | otherwise = ord c - ord 'A' + 10
    clamp :: Integer -> Integer
    clamp n = max (toInteger (minBound :: Int64)) (min (toInteger (maxBound :: Int64)) n)

-- | A whole number or a character constant's value (C: @parse_number@).
--
-- >>> map parseNumber ["10", "0xffffffff", "'a'", "'\\n'", "x"]
-- [Just 10,Just (-1),Just 97,Just 10,Nothing]
parseNumber :: String -> Maybe Int32
parseNumber token = case token of
  '\'' : '\\' : rest -> Just $ case rest of
    'n' : _ -> 10
    't' : _ -> 9
    '0' : _ -> 0
    c : _ -> fromIntegral (ord c .&. 0xff)
    [] -> 0
  '\'' : c : _ -> Just (fromIntegral (ord c .&. 0xff))
  [] -> Nothing
  _ -> (\n -> fromIntegral (fromInteger n :: Word32)) <$> strtollWhole token

-- | An operand as written (C: @classify_operand@).
--
-- >>> let o = classifyOperand "-8($fp)" in (operandKind o, operandRegister o, operandNumber o)
-- (OperandMemory,30,-8)
-- >>> let o = classifyOperand "table($t0)" in (operandKind o, operandLabel o)
-- (OperandMemory,"table")
-- >>> map (operandKind . classifyOperand) ["$t0", "$f2", "12", "loop"]
-- [OperandRegister,OperandLabel,OperandNumber,OperandLabel]
classifyOperand :: String -> Operand
classifyOperand token = case break (== '(') token of
  (before, '(' : after) ->
    let inside :: String
        inside = takeWhile (/= ')') (take 63 after)
        base :: Int
        base = case inside of
          '$' : name -> registerNumberOf name
          _ -> -1
     in if base < 0
          then label
          else case parseNumber before of
            Just n | not (null before) -> label {operandKind = OperandMemory, operandRegister = base, operandNumber = n}
            _ -> label {operandKind = OperandMemory, operandRegister = base, operandLabel = before}
  _ -> case token of
    '$' : name | registerNumberOf name >= 0 -> label {operandKind = OperandRegister, operandRegister = registerNumberOf name}
    '$' : _ -> label
    _ -> maybe label (\n -> label {operandKind = OperandNumber, operandNumber = n}) (parseNumber token)
  where
    label :: Operand
    label = Operand {operandKind = OperandLabel, operandText = take 63 token, operandRegister = -1, operandNumber = 0, operandLabel = ""}

-- | The instruction on a source line (without its line number prefix):
-- labels and the trailing comment dropped.  Gives the statement and the
-- instruction as written, single-spaced (C: @explain_parse_statement@);
-- Nothing for a line with no instruction.
--
-- >>> fmap snd (parseStatement "loop:  addi $t0,$t0, -1   # count down")
-- Just "addi $t0, $t0, -1"
-- >>> fmap snd (parseStatement "  li $a0, ' '")
-- Just "li $a0, ' '"
parseStatement :: String -> Maybe (Statement, String)
parseStatement text
  | null mnemonic || length mnemonic >= 16 = Nothing
  | otherwise = Just (Statement {statementMnemonic = mnemonic, statementOperands = map classifyOperand tokens}, take 159 shown)
  where
    afterLabels :: String -> String
    afterLabels string =
      let at :: String
          at = dropWhile (`elem` " \t") string
          name :: String
          name = takeWhile isNameCharacter at
       in case drop (length name) at of
            ':' : rest | not (null name) -> afterLabels rest
            _ -> at
    isNameCharacter :: Char -> Bool
    isNameCharacter c = (isAscii c && isAlphaNum c) || c `elem` "_.$"
    start :: String
    start = afterLabels text
    mnemonic :: String
    mnemonic = takeWhile (\c -> not (isCSpace c) && c /= '#') start
    tokens :: [String]
    tokens = operands (4 :: Int) (drop (length mnemonic) start)
    shown :: String
    shown = mnemonic ++ concat (zipWith (++) (" " : repeat ", ") tokens)
    operands :: Int -> String -> [String]
    operands 0 _ = []
    operands left string = case dropWhile (`elem` " \t,\r") string of
      [] -> []
      c : _ | c == '#' || c == '\n' -> []
      rest -> case operandToken rest of
        (token, after) -> token : operands (left - 1) after
    -- One operand: up to a separator outside parentheses and quotes, or a
    -- `#` outside quotes; spaces outside quotes are dropped.
    operandToken :: String -> (String, String)
    operandToken = go (0 :: Int) False []
      where
        go :: Int -> Bool -> String -> String -> (String, String)
        go depth quoted acc string = case string of
          c : rest
            | c /= '\n' && c /= '\r' ->
                let quoted' :: Bool
                    quoted' = if c == '\'' then not quoted else quoted
                    separates :: Bool
                    separates = c `elem` ", \t"
                    depth' :: Int
                    depth'
                      | not quoted' && c == '(' = depth + 1
                      | not quoted' && c == ')' = depth - 1
                      | otherwise = depth
                    acc' :: String
                    acc' = if (quoted' || c `notElem` " \t") && length acc + 1 < 64 then c : acc else acc
                 in if not quoted' && (c == '#' || (depth == 0 && separates))
                      then (reverse acc, string)
                      else go depth' quoted' acc' rest
          _ -> (reverse acc, string)

-- | The kind of a statement, by its mnemonic and operand count
-- (C: @explain_statement_kind@).
--
-- >>> map (statementKind . maybe emptyStatement fst . parseStatement) ["sw $t0, 0($sp)", "bne $t0, $t1, x", "jr $ra", "syscall", "mfc0 $t0, $12"]
-- [StatementStore,StatementBranch,StatementReturn,StatementSyscall,StatementUnknown]
statementKind :: Statement -> StatementKind
statementKind statement
  | statementMnemonic statement == "syscall" = StatementSyscall
  | otherwise = case formShape <$> findForm statement of
      Nothing -> StatementUnknown
      Just ShapeStore -> StatementStore
      Just ShapeBranchTwo -> StatementBranch
      Just ShapeBranchZero -> StatementBranch
      Just ShapeGoto -> StatementGoto
      Just ShapeCall -> StatementCall
      Just ShapeCallRegister -> StatementCall
      Just ShapeJumpRegister -> StatementReturn
      Just _ -> StatementPlain

-- | An operand as a C value: a register is a variable named without its
-- @$@, and register 0 is the constant 0 (C: @c_value@).
cValue :: Operand -> String
cValue operand
  | operandKind operand == OperandRegister = if operandRegister operand == 0 then "0" else registerNames !! operandRegister operand
  | otherwise = operandText operand

-- | A memory operand of a load or store as a C lvalue: the SYMBOL TABLE's
-- variable when it has one (the lookup function gives it), else a pointer
-- expression (C: @explain_render_memory@).
--
-- >>> renderMemory (const Nothing) "lw" (classifyOperand "-8($fp)")
-- "*(int32_t *)(fp - 8)"
-- >>> renderMemory (const Nothing) "lbu" (classifyOperand "($t0)")
-- "*(uint8_t *)t0"
-- >>> renderMemory (const Nothing) "sw" (classifyOperand "table+4")
-- "*(int32_t *)((char *)&table + 4)"
-- >>> renderMemory (const (Just "sum")) "sw" (classifyOperand "-8($fp)")
-- "sum"
renderMemory :: (String -> Maybe String) -> String -> Operand -> String
renderMemory variableOf mnemonic operand = case variableOf (operandText operand) of
  Just variable -> variable
  Nothing
    | operandKind operand /= OperandMemory -> case break (== '+') (operandText operand) of
        (_, []) -> operandText operand
        (name, _ : constant) -> printf "*(%s *)((char *)&%s + %s)" cType name constant
    | not (null (operandLabel operand)) -> printf "*(%s *)((char *)&%s + %s)" cType (operandLabel operand) base
    | operandNumber operand == 0 -> printf "*(%s *)%s" cType base
    | otherwise ->
        printf "*(%s *)(%s %c %d)" cType base (if operandNumber operand < 0 then '-' else '+') (abs (toInteger (operandNumber operand)))
  where
    cType :: String
    cType = case [formType f | f <- forms, not (null (formType f)), formMnemonic f == mnemonic] of
      [] -> "int32_t"
      types -> last types
    base :: String
    base = registerNames !! operandRegister operand

-- | A statement as a C statement; Nothing when the mnemonic has no C
-- rendering (C: @explain_render_c@).
--
-- >>> renderC (const Nothing) (maybe emptyStatement fst (parseStatement "addiu $sp, $sp, -8"))
-- Just "sp = sp - 8;"
-- >>> renderC (const Nothing) (maybe emptyStatement fst (parseStatement "bgeu $t0, $t1, done"))
-- Just "if ((uint32_t)t0 >= (uint32_t)t1) goto done;"
-- >>> renderC (const Nothing) (maybe emptyStatement fst (parseStatement "div $t0, $t1"))
-- Just "lo = t0 / t1; hi = t0 % t1;"
renderC :: (String -> Maybe String) -> Statement -> Maybe String
renderC variableOf statement = take 159 . render <$> findForm statement
  where
    operand :: Int -> Operand
    operand = operandAt statement
    value :: Int -> String
    value n = if statementCount statement > n then cValue (operand n) else ""
    first :: String
    first = value 0
    second :: String
    second = value 1
    third :: String
    third = value 2
    memory :: String
    memory = take 127 (renderMemory variableOf (statementMnemonic statement) (operand 1))
    render :: Form -> String
    render f =
      let cast :: String
          cast = if formUnsigned f then "(uint32_t)" else ""
          operator :: String
          operator = formOperator f
       in case formShape f of
            ShapeBinary
              | operator == "+" && operandKind (operand 2) == OperandNumber && operandNumber (operand 2) < 0 ->
                  printf "%s = %s - %d;" first second (negate (toInteger (operandNumber (operand 2))))
              | otherwise -> printf "%s = %s%s %s %s;" first cast second operator third
            ShapeNor -> printf "%s = ~(%s | %s);" first second third
            ShapeCompare -> printf "%s = (%s%s %s %s%s);" first cast second operator cast third
            ShapeCopy -> printf "%s = %s;" first second
            ShapeUnary -> printf "%s = %s%s;" first operator second
            ShapeAbsolute -> printf "%s = abs(%s);" first second
            ShapeLoadUpper -> printf "%s = %s << 16;" first second
            ShapeLoad -> printf "%s = %s;" first memory
            ShapeStore -> printf "%s = %s;" memory first
            ShapeBranchTwo -> printf "if (%s%s %s %s%s) goto %s;" cast first operator cast second third
            ShapeBranchZero -> printf "if (%s %s 0) goto %s;" first operator second
            ShapeGoto -> printf "goto %s;" first
            ShapeCall -> printf "%s();" first
            ShapeJumpRegister
              | operandKind (operand 0) == OperandRegister && operandRegister (operand 0) == 31 -> "return;"
              | otherwise -> printf "goto *%s;" first
            ShapeCallRegister -> printf "(*%s)();" (if statementCount statement == 2 then second else first)
            ShapeMultiply -> printf "lo = %s%s * %s%s;" cast first cast second
            ShapeDivide -> printf "lo = %s%s / %s%s; hi = %s%s %% %s%s;" cast first cast second cast first cast second
            ShapeFromHighLow -> printf "%s = %s;" first operator
            ShapeToHighLow -> printf "%s = %s;" operator first
            ShapeNothing -> ";"

-- | A branch's condition with values in place of names (@3 > 10@, or
-- @t0 (3) > 10@ when named), the registers read through the function, and
-- whether it holds; Nothing when the statement is not a conditional branch
-- or an operand's value is unknown (C: @explain_branch_condition@).
--
-- >>> branchCondition (const 3) True (maybe emptyStatement fst (parseStatement "bgt $t0, 10, done"))
-- Just ("t0 (3) > 10",False)
-- >>> branchCondition (const (-1)) False (maybe emptyStatement fst (parseStatement "bltu $t0, $t1, done"))
-- Just ("0xffffffff < 0xffffffff",False)
-- >>> branchCondition (const 70000) False (maybe emptyStatement fst (parseStatement "bne $t0, $zero, done"))
-- Just ("0x00011170 != 0",True)
branchCondition :: (Int -> Int32) -> Bool -> Statement -> Maybe (String, Bool)
branchCondition registers named statement = do
  f :: Form <- findForm statement
  if formShape f /= ShapeBranchTwo && formShape f /= ShapeBranchZero
    then Nothing
    else do
      left :: Int32 <- operandValue (operandAt statement 0)
      right :: Int32 <- if formShape f == ShapeBranchTwo then operandValue (operandAt statement 1) else Just 0
      let widen :: Int32 -> Integer
          widen v = if formUnsigned f then toInteger (fromIntegral v :: Word32) else toInteger v
          a :: Integer
          a = widen left
          b :: Integer
          b = widen right
          holds :: Bool
          holds = case formOperator f of
            "==" -> a == b
            "!=" -> a /= b
            "<" -> a < b
            "<=" -> a <= b
            ">" -> a > b
            _ -> a >= b
          leftText :: String
          leftText = valueText (operandAt statement 0) left (formUnsigned f)
          text :: String
          text
            | formShape f == ShapeBranchTwo = printf "%s %s %s" leftText (formOperator f) (valueText (operandAt statement 1) right (formUnsigned f))
            | otherwise = printf "%s %s 0" leftText (formOperator f)
      Just (text, holds)
  where
    operandValue :: Operand -> Maybe Int32
    operandValue operand = case operandKind operand of
      OperandRegister -> Just (if operandRegister operand == 0 then 0 else registers (operandRegister operand))
      OperandNumber -> Just (operandNumber operand)
      _ -> Nothing
    valueText :: Operand -> Int32 -> Bool -> String
    valueText operand value isUnsigned =
      let -- A value too large to be a count is an address or a bit pattern.
          -- An unsigned value is measured as unsigned, so -1 is 0xffffffff.
          isCount :: Bool
          isCount
            | isUnsigned = (fromIntegral value :: Word32) <= 65535
            | otherwise = value >= -32768 && value <= 65535
          number :: String
          number
            | not isCount = printf "0x%08x" (fromIntegral value :: Word32)
            | isUnsigned = show (fromIntegral value :: Word32)
            | otherwise = show value
       in if named && operandKind operand == OperandRegister && operandRegister operand /= 0
            then printf "%s (%s)" (registerNames !! operandRegister operand) number
            else number

-- | The label a branch, goto or call names (C: @explain_statement_target@).
--
-- >>> statementTarget (maybe emptyStatement fst (parseStatement "beq $t0, $zero, done"))
-- Just "done"
statementTarget :: Statement -> Maybe String
statementTarget statement = case formShape <$> findForm statement of
  Just ShapeBranchTwo -> Just (operandText (operandAt statement 2))
  Just ShapeBranchZero -> Just (operandText (operandAt statement 1))
  Just ShapeGoto -> Just (operandText (operandAt statement 0))
  Just ShapeCall -> Just (operandText (operandAt statement 0))
  _ -> Nothing
