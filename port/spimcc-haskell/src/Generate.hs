{-# LANGUAGE LambdaCase #-}

-- |
-- From a program's syntax to MIPS assembly for spimulator.  Every expression leaves its
-- value in @$t0@, and a left operand waits on the stack while the right one is computed.
-- Every parameter and local variable has a slot in the stack frame.
module Generate (generate) where

import Control.Monad (unless, void, when, zipWithM_)
import Control.Monad.RWS.Strict (RWST, asks, evalRWST, gets, lift, local, modify, tell)
import Data.Char (ord)
import Data.Foldable (for_, traverse_)
import Data.Int (Int8)
import Data.List (intercalate)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Syntax

-- | What a name means where it is used.
data Meaning
  = -- | a parameter or a local variable, at this offset from @$fp@
    Slot Int Type
  | -- | a file-scope variable
    Global Type
  | -- | a function, and what it returns
    Routine Type
  deriving (Eq, Show)

-- | Where the code being written is.
data Context = Context
  { names :: Map String Meaning,
    -- | the function's label
    routine :: String,
    -- | what the function returns
    returned :: Type,
    -- | the statement's line, for an error
    currentLine :: Int,
    -- | where @break@ and @continue@ go, inside a loop
    loop :: Maybe (String, String)
  }

-- | The assembly written so far: the lines of @.data@, and those of @.text@.
data Assembly = Assembly [String] [String]

instance Semigroup Assembly where
  Assembly data1 text1 <> Assembly data2 text2 = Assembly (data1 <> data2) (text1 <> text2)

instance Monoid Assembly where
  mempty = Assembly [] []

-- | The state is the number of labels made; an error is its line and its text.
type Generate = RWST Context Assembly Int (Either (Int, String))

-- | A program's assembly, or the line and the text of the first error.
--
-- >>> generate [Function 3 (Declaration "f" Void) [] (Just (Body [] [Statement 4 Break]))]
-- Left (4,"break or continue outside a loop")
generate :: [Item] -> Either (Int, String) String
generate program = layout . snd <$> evalRWST (items program) (Context Map.empty "" Void 0 Nothing) 0
  where
    layout :: Assembly -> String
    layout (Assembly dataLines textLines) =
      unlines (["# Compiled by spimcc-haskell from SpimC.", "        .data"] ++ dataLines ++ ["        .text", "        .globl main"] ++ textLines)

-- * Writing assembly

refuse :: String -> Generate a
refuse message = asks currentLine >>= \at -> lift (Left (at, message))

emit :: String -> Generate ()
emit instruction = tell (Assembly [] ["        " ++ instruction])

label :: String -> Generate ()
label text = tell (Assembly [] [text ++ ":"])

dataLine :: String -> Generate ()
dataLine text = tell (Assembly [text] [])

-- | A label no other part of the program has.
newLabel :: String -> Generate String
newLabel kind = do
  modify (+ 1)
  gets (\number -> kind ++ "_" ++ show number)

push, pop :: Generate ()
push = emit "addiu $sp, $sp, -4" >> emit "sw $t0, 0($sp)"
pop = emit "lw $t1, 0($sp)" >> emit "addiu $sp, $sp, 4"

-- * Declarations

-- | Each declaration in turn, with the names of those before it.
items :: [Item] -> Generate ()
items [] = pure ()
items (declared : rest) = do
  meaning :: (String, Meaning) <- local (\context -> context {currentLine = start}) $ case declared of
    Variable _ (Declaration n t) first -> (n, Global t) <$ variable n t first
    Function _ (Declaration n t) parameters contents ->
      (n, Routine t) <$ with (n, Routine t) (traverse_ (function n t parameters) contents)
  with meaning (items rest)
  where
    start :: Int
    start = case declared of
      Variable at _ _ -> at
      Function at _ _ _ -> at
    with :: (String, Meaning) -> Generate a -> Generate a
    with (n, meaning) = local (\context -> context {names = Map.insert n meaning (names context)})

-- | A file-scope variable's place in @.data@, on a word boundary.
variable :: String -> Type -> Initializer -> Generate ()
variable n t first = do
  -- before the variable's own label, since it is a line of data too
  contents :: [String] <- case first of
    Zero -> pure [".space " ++ show (sizeOf t)]
    -- filled with zeros, or cut, to the array's length
    Characters text -> pure [bytes (take (sizeOf t) (text ++ repeat '\0'))]
    PointerTo text -> (\at -> [".word " ++ at]) <$> string text
    Constants values -> do
      shown :: [String] <- traverse constant values
      pure
        [ directive ++ intercalate ", " shown,
          ".space " ++ show (max 0 (sizeOf t - length values * sizeOf element))
        ]
  dataLine "        .align 2"
  dataLine (n ++ ":")
  traverse_ (dataLine . ("        " ++)) contents
  where
    element :: Type
    element = case t of
      Array _ inner -> inner
      _ -> t
    directive :: String
    directive = case sizeOf element of
      1 -> ".byte "
      2 -> ".half "
      _ -> ".word "
    constant :: Constant -> Generate String
    constant (Literal number) = pure (show number)
    constant (AddressOfName used) = do
      meaning :: Maybe Meaning <- asks (Map.lookup used . names)
      case meaning of
        Just (Global (Array _ _)) -> pure used
        Just (Routine _) -> pure used
        _ -> refuse "an initializer must be a constant or an array's name"

-- | A string literal's bytes in @.data@; its label.
string :: String -> Generate String
string text = do
  at :: String <- newLabel "string"
  dataLine (at ++ ":")
  dataLine ("        " ++ bytes (text ++ "\0"))
  pure at

bytes :: String -> String
bytes text = ".byte " ++ intercalate ", " [show (fromIntegral (ord c) :: Int8) | c <- text]

-- | A function: build the frame, store the parameters, run the body, pop the frame.
function :: String -> Type -> [Declaration] -> Body -> Generate ()
function n result parameters (Body locals statements) = do
  label own
  emit ("addiu $sp, $sp, -" ++ show size)
  emit ("sw $ra, " ++ show (size - 4) ++ "($sp)")
  emit ("sw $fp, " ++ show (size - 8) ++ "($sp)")
  emit ("addiu $fp, $sp, " ++ show size)
  zipWithM_
    (\register offset -> emit ("sw $a" ++ show register ++ ", " ++ show offset ++ "($fp)"))
    (take (length parameters) [0 :: Int ..])
    offsets
  local
    (\context -> context {names = Map.union slots (names context), routine = own, returned = result, loop = Nothing})
    (traverse_ statement statements)
  label (own ++ "_return")
  traverse_ emit ["lw $ra, -4($fp)", "move $sp, $fp", "lw $fp, -8($sp)", "jr $ra"]
  where
    -- the entry point, whichever name the program gives it, is main
    own :: String
    own = if n `elem` ["_start", "my_main"] then "main" else n
    declared :: [Declaration]
    declared = parameters ++ locals
    -- \$ra and $fp are at -4 and -8; each variable is below the one before it
    offsets :: [Int]
    offsets = drop 1 (scanl (\offset d -> offset - roundUp 4 (sizeOf (declaredType d))) (-8) declared)
    size :: Int
    size = roundUp 8 (negate (minimum (-8 : offsets)))
    -- a name declared twice means its last declaration
    slots :: Map String Meaning
    slots = Map.fromList (zipWith (\d offset -> (declaredName d, Slot offset (declaredType d))) declared offsets)
    roundUp :: Int -> Int -> Int
    roundUp multiple count = (count + multiple - 1) `div` multiple * multiple

-- * Statements

statement :: Statement -> Generate ()
statement (Statement at what) = local (\context -> context {currentLine = at}) $ case what of
  Assign target source -> assignTo target (\_ _ -> void (value source))
  Update operator target source -> assignTo target $ \t current -> do
    emit (load t ++ "$t0, " ++ current)
    push
    right :: Type <- value source
    void (binary operator t right)
  Evaluate expression -> do
    result :: (Type, Maybe Place) <- place expression
    when (isJust (snd result)) (refuse "a statement must assign or call")
  Block statements -> traverse_ statement statements
  If test yes no -> do
    otherwise' :: String <- newLabel "if_else"
    end :: String <- newLabel "if_end"
    branchUnless test otherwise'
    statement yes
    emit ("j " ++ end)
    label otherwise'
    traverse_ statement no
    label end
  While test contents -> statement (Statement at (For Nothing (Just test) Nothing contents))
  DoWhile contents test -> do
    top :: String <- newLabel "do_top"
    again :: String <- newLabel "do_test"
    end :: String <- newLabel "do_end"
    label top
    inLoop end again (statement contents)
    label again
    void (value test)
    emit ("bnez $t0, " ++ top)
    label end
  For start test step contents -> do
    top :: String <- newLabel "loop_test"
    next :: String <- newLabel "loop_step"
    end :: String <- newLabel "loop_end"
    traverse_ statement start
    label top
    for_ test (`branchUnless` end)
    inLoop end next (statement contents)
    label next
    traverse_ statement step
    emit ("j " ++ top)
    label end
  Break -> leave fst
  Continue -> leave snd
  Return result -> do
    wanted :: Type <- asks returned
    for_ result $ \expression -> do
      given :: Type <- value expression
      unless (given == wanted) (narrow wanted)
      emit "move $v0, $t0"
    own :: String <- asks routine
    emit ("j " ++ own ++ "_return")
  where
    branchUnless :: Expression -> String -> Generate ()
    branchUnless test target = value test >> emit ("beqz $t0, " ++ target)
    inLoop :: String -> String -> Generate a -> Generate a
    inLoop end next = local (\context -> context {loop = Just (end, next)})
    leave :: ((String, String) -> String) -> Generate ()
    leave which =
      asks loop >>= maybe (refuse "break or continue outside a loop") (\labels -> emit ("j " ++ which labels))

-- | Store into a variable what the given code leaves in @$t0@.  That code gets the
-- variable's type and operand.  An address is computed once, before the value, and waits
-- on the stack.
assignTo :: Expression -> (Type -> String -> Generate ()) -> Generate ()
assignTo target compute = do
  found :: (Type, Maybe Place) <- place target
  case found of
    (Array _ _, _) -> refuse "an array cannot be assigned to"
    (_, Nothing) -> refuse "assignment needs a variable"
    (t, Just InT0) -> do
      push
      compute t "0($t0)"
      pop
      emit (store t ++ "$t0, 0($t1)")
    (t, Just (At operand)) -> do
      compute t operand
      emit (store t ++ "$t0, " ++ operand)
  where
    store :: Type -> String
    store t = case sizeOf t of
      1 -> "sb "
      2 -> "sh "
      _ -> "sw "

load :: Type -> String
load Char = "lb "
load (Signed 1) = "lb "
load (Signed 2) = "lh "
load (Unsigned 1) = "lbu "
load (Unsigned 2) = "lhu "
load _ = "lw "

-- | Make the value in @$t0@ one that the type holds: keep its low bytes, and extend them.
narrow :: Type -> Generate ()
narrow t = case t of
  Char -> signExtend 24
  Signed 1 -> signExtend 24
  Signed 2 -> signExtend 16
  Unsigned 1 -> emit "andi $t0, $t0, 255"
  Unsigned 2 -> emit "andi $t0, $t0, 65535"
  _ -> pure ()
  where
    signExtend :: Int -> Generate ()
    signExtend bits = traverse_ (\shift -> emit (shift ++ " $t0, $t0, " ++ show bits)) ["sll", "sra"]

-- * Expressions

-- | Where a variable is.
data Place
  = -- | an operand: a slot of the frame, or a label
    At String
  | -- | at the address in @$t0@
    InT0
  deriving (Eq, Show)

-- | Write the code that leaves an expression's value in @$t0@; its type.
value :: Expression -> Generate Type
value expression = do
  found :: (Type, Maybe Place) <- place expression
  case found of
    (t, Nothing) -> pure t
    (Array _ element, Just at) -> Pointer element <$ address at
    (t, Just (At operand)) -> t <$ emit (load t ++ "$t0, " ++ operand)
    (t, Just InT0) -> t <$ emit (load t ++ "$t0, 0($t0)")

-- | Leave a place's address in @$t0@.
address :: Place -> Generate ()
address (At operand) = emit ("la $t0, " ++ operand)
address InT0 = pure ()

-- | An expression's type, and its place if it is a variable; the value of anything else
-- is left in @$t0@.
place :: Expression -> Generate (Type, Maybe Place)
place expression = case expression of
  Number n -> computed (Signed 4) (emit ("li $t0, " ++ show n))
  Text text -> computed (Pointer Char) (string text >>= \at -> emit ("la $t0, " ++ at))
  Name n
    | Just limit <- lookup n limits -> computed (Signed 4) (emit ("li $t0, " ++ limit))
    | otherwise -> named n
  -- a variable of the function hides the definition
  Defined n meaning ->
    asks (Map.lookup n . names) >>= \case
      Just (Slot _ _) -> named n
      _ -> (,Nothing) <$> value meaning
  Call n arguments -> (,Nothing) <$> call n arguments
  Dereference pointer -> do
    t :: Type <- value pointer
    case t of
      Pointer target -> pure (target, Just InT0)
      _ -> refuse "* and [] need a pointer or an array"
  AddressOf variable' -> do
    found :: (Type, Maybe Place) <- place variable'
    case found of
      (_, Nothing) -> refuse "& needs a variable"
      (Array _ element, Just at) -> computed (Pointer element) (address at)
      (t, Just at) -> computed (Pointer t) (address at)
  Unary Not operand -> computed (Signed 4) (value operand >> emit "seq $t0, $t0, $zero")
  Unary Negate operand -> (,Nothing) <$> (value operand <* emit "negu $t0, $t0")
  Unary Complement operand -> (,Nothing) <$> (value operand <* emit "not $t0, $t0")
  -- (void)name marks a name as unused, and evaluates nothing
  Cast Void operand -> computed Void (void (place operand))
  Cast t operand -> computed t (value operand >> narrow t)
  SizeOfType t -> size t
  SizeOfName n -> typeOf n >>= size
  SizeOfElement n ->
    typeOf n >>= \case
      Array _ element -> size element
      Pointer element -> size element
      _ -> refuse "sizeof name[N] needs an array or a pointer"
  Binary operator left right -> do
    leftType :: Type <- value left
    push
    rightType :: Type <- value right
    (,Nothing) <$> binary operator leftType rightType
  And left right -> shortCircuit "beqz" "0" left right
  Or left right -> shortCircuit "bnez" "1" left right
  where
    computed :: Type -> Generate () -> Generate (Type, Maybe Place)
    computed t code = (t, Nothing) <$ code
    size :: Type -> Generate (Type, Maybe Place)
    size t = computed (Unsigned 4) (emit ("li $t0, " ++ show (sizeOf t)))
    -- the names <limits.h> and <stdint.h> give the ends of the types' ranges
    limits :: [(String, String)]
    limits =
      [ ("CHAR_MIN", "-128"),
        ("CHAR_MAX", "127"),
        ("INT_MIN", "-2147483648"),
        ("INT_MAX", "2147483647"),
        ("INT32_MIN", "-2147483648"),
        ("INT32_MAX", "2147483647")
      ]
    named :: String -> Generate (Type, Maybe Place)
    named n =
      asks (Map.lookup n . names) >>= \case
        Just (Slot offset t) -> pure (t, Just (At (show offset ++ "($fp)")))
        Just (Global t) -> pure (t, Just (At n))
        Just (Routine _) -> computed (Pointer Void) (emit ("la $t0, " ++ n))
        Nothing -> refuse ("undeclared name " ++ n)
    typeOf :: String -> Generate Type
    typeOf n =
      asks (Map.lookup n . names) >>= \case
        Just (Slot _ t) -> pure t
        Just (Global t) -> pure t
        _ -> refuse "sizeof needs a declared name or a type"
    -- the right operand is evaluated only when the left one does not decide
    shortCircuit :: String -> String -> Expression -> Expression -> Generate (Type, Maybe Place)
    shortCircuit branch decided left right = computed (Signed 4) $ do
      known :: String <- newLabel "logical_known"
      end :: String <- newLabel "logical_end"
      void (value left)
      emit (branch ++ " $t0, " ++ known)
      void (value right)
      emit "sne $t0, $t0, $zero"
      emit ("j " ++ end)
      label known
      emit ("li $t0, " ++ decided)
      label end

-- | Pop the left operand into @$t1@ and apply an operator to it and @$t0@.  A pointer
-- counts in elements: the integer added to it is scaled, and so is the difference of two.
-- Unsigned operands, pointers among them, divide, shift and compare as unsigned; a shift
-- looks only at its left operand.
binary :: BinaryOperator -> Type -> Type -> Generate Type
binary operator left right = do
  when (sums && not (isPointer right)) (scale "$t0" left)
  pop
  when (sums && not (isPointer left)) (scale "$t1" right)
  emit (instruction ++ " $t0, $t1, $t0")
  if sums && isPointer left && isPointer right
    then Signed 4 <$ unless (elementShift left == 0) (emit ("sra $t0, $t0, " ++ show (elementShift left)))
    else pure result
  where
    sums :: Bool
    sums = operator `elem` [Add, Subtract]
    isPointer :: Type -> Bool
    isPointer t = case t of
      Pointer _ -> True
      _ -> False
    -- how far to shift left to multiply by the size of what a pointer points at
    elementShift :: Type -> Int
    elementShift t = case t of
      Pointer element -> sizeOf element `div` 2
      _ -> 0
    scale :: String -> Type -> Generate ()
    scale register t = unless (elementShift t == 0) (emit ("sll " ++ register ++ ", " ++ register ++ ", " ++ show (elementShift t)))
    isUnsigned :: Type -> Bool
    isUnsigned t = isPointer t || t == Unsigned 4
    unsigned :: Bool
    unsigned = isUnsigned left || (isUnsigned right && operator `notElem` [ShiftLeft, ShiftRight])
    result :: Type
    result
      | operator `elem` [Less, LessOrEqual, Greater, GreaterOrEqual, Equal, NotEqual] = Signed 4
      | sums && isPointer left = left
      | sums && isPointer right = right
      | unsigned = Unsigned 4
      | otherwise = Signed 4
    -- the instruction, and the one for unsigned operands
    signedOr :: String -> String -> String
    signedOr signed other = if unsigned then other else signed
    instruction :: String
    instruction = case operator of
      Multiply -> "mul"
      Divide -> signedOr "div" "divu"
      Remainder -> signedOr "rem" "remu"
      Add -> "addu"
      Subtract -> "subu"
      ShiftLeft -> "sllv"
      ShiftRight -> signedOr "srav" "srlv"
      Less -> signedOr "slt" "sltu"
      LessOrEqual -> signedOr "sle" "sleu"
      Greater -> signedOr "sgt" "sgtu"
      GreaterOrEqual -> signedOr "sge" "sgeu"
      Equal -> "seq"
      NotEqual -> "sne"
      BitAnd -> "and"
      BitXor -> "xor"
      BitOr -> "or"

-- | A call: the arguments in @$a0@ to @$a3@, the result in @$t0@.  The @io.h@ and @os.h@
-- functions are syscalls.  A function the file does not declare returns an @int32_t@.
call :: String -> [Expression] -> Generate Type
call n arguments = do
  traverse_ (\argument -> value argument >> push) arguments
  traverse_
    (\register -> emit ("lw $a" ++ show register ++ ", 0($sp)") >> emit "addiu $sp, $sp, 4")
    (reverse (take (length arguments) [0 :: Int ..]))
  case n of
    "print_string" -> syscall Void 4
    "print_int" -> syscall Void 1
    "print_char" -> syscall Void 11
    "read_char" -> syscall (Signed 4) 12
    "os_exit" -> syscall Void 17
    "os_open" -> syscall (Signed 4) 13
    "os_read" -> syscall (Signed 4) 14
    "os_write" -> syscall (Signed 4) 15
    "os_close" -> syscall (Signed 4) 16
    -- the number goes through the pointer; $a3 is not 0 at the end of the input
    "read_int_from_stdin" -> syscall (Signed 4) 5 <* emit "sw $v0, 0($a0)" <* emit "move $t0, $a3"
    "os_brk" -> breakTo
    _ -> do
      emit ("jal " ++ n)
      emit "move $t0, $v0"
      meaning :: Maybe Meaning <- asks (Map.lookup n . names)
      pure $ case meaning of
        Just (Routine t) -> t
        _ -> Signed 4
  where
    syscall :: Type -> Int -> Generate Type
    syscall t number = t <$ traverse_ emit ["li $v0, " ++ show number, "syscall", "move $t0, $v0"]
    -- os_brk takes the new end of the heap, or 0 to ask for the present one; syscall 9
    -- takes a number of bytes to add, and returns the old end
    breakTo :: Generate Type
    breakTo = do
      end :: String <- newLabel "brk_end"
      traverse_ emit ["move $t1, $a0", "li $a0, 0", "li $v0, 9", "syscall", "move $t0, $v0", "beqz $t1, " ++ end]
      traverse_ emit ["subu $a0, $t1, $t0", "li $v0, 9", "syscall", "move $t0, $t1"]
      label end
      pure (Pointer Void)
