-- |
-- The syntax of SpimC, the language spimcc compiles.  These types, with "Parser",
-- define the language: a program is in SpimC when the parser accepts it and
-- "Generate" can give every name in it a meaning.  In prose:
-- tasks/reference/spimc-subset.md.
--
-- A program in SpimC is also a valid C program.  The compiler does not look for every
-- error a C compiler would report (a call with the wrong arguments, say).
module Syntax where

import Data.Int (Int32)

-- | A type.  An @Array@ is only ever the type of a declared variable: used in an
-- expression it becomes a pointer to its first element.
data Type
  = Void
  | Char
  | -- | a signed integer of this many bytes: @int8_t@, @int16_t@ and @int32_t@.
    -- @int@ and @long@ are @int32_t@.
    Signed Int
  | -- | an unsigned one: @uint8_t@, @uint16_t@ and @uint32_t@.  @unsigned char@ is
    -- @uint8_t@; @unsigned int@ and @size_t@ are @uint32_t@.
    Unsigned Int
  | Pointer Type
  | Array Int Type
  deriving (Eq, Show)

-- | Bytes a variable of the type takes.
--
-- >>> map sizeOf [Char, Unsigned 2, Pointer Char, Array 5 (Signed 4)]
-- [1,2,4,20]
sizeOf :: Type -> Int
sizeOf t = case t of
  -- void's 1 is GNU C's: it makes void * arithmetic count bytes
  Void -> 1
  Char -> 1
  Signed bytes -> bytes
  Unsigned bytes -> bytes
  Pointer _ -> 4
  Array count element -> count * sizeOf element

-- | An operator that evaluates both its operands.
data BinaryOperator
  = Multiply
  | Divide
  | Remainder
  | Add
  | Subtract
  | ShiftLeft
  | ShiftRight
  | Less
  | LessOrEqual
  | Greater
  | GreaterOrEqual
  | Equal
  | NotEqual
  | BitAnd
  | BitXor
  | BitOr
  deriving (Eq, Show)

-- | An operator before its operand.
data UnaryOperator = Negate | Not | Complement
  deriving (Eq, Show)

-- | An expression.  @a[i]@ is @*(a + i)@, as in C.
data Expression
  = -- | a number or a character; an @int32_t@, whatever its suffix
    Number Int32
  | -- | a string literal, without its final 0
    Text String
  | -- | a variable, or a function's address
    Name String
  | -- | a @#define@d name, and the expression it stands for
    Defined String Expression
  | Call String [Expression]
  | Dereference Expression
  | AddressOf Expression
  | Unary UnaryOperator Expression
  | Cast Type Expression
  | SizeOfType Type
  | SizeOfName String
  | -- | @sizeof name[0]@
    SizeOfElement String
  | Binary BinaryOperator Expression Expression
  | And Expression Expression
  | Or Expression Expression
  deriving (Eq, Show)

-- | A statement and the line it starts on.
data Statement = Statement {line :: Int, action :: Action}
  deriving (Eq, Show)

-- | What a statement does.  Assignment is a statement, not an expression.
data Action
  = Assign Expression Expression
  | -- | @a op= b@; @a++@ is @a += 1@
    Update BinaryOperator Expression Expression
  | -- | a call, or @(void)name@
    Evaluate Expression
  | Block [Statement]
  | If Expression Statement (Maybe Statement)
  | While Expression Statement
  | DoWhile Statement Expression
  | -- | start, test, step, body
    For (Maybe Statement) (Maybe Expression) (Maybe Statement) Statement
  | Break
  | Continue
  | Return (Maybe Expression)
  deriving (Eq, Show)

-- | A declared name.
data Declaration = Declaration {declaredName :: String, declaredType :: Type}
  deriving (Eq, Show)

-- | A file-scope variable's first value.
data Initializer
  = Zero
  | -- | a @char@ array's string, without its final 0
    Characters String
  | -- | a pointer to a string literal
    PointerTo String
  | Constants [Constant]
  deriving (Eq, Show)

-- | One value in a file-scope initializer.
data Constant
  = Literal Int32
  | -- | an array or a function, named for its address
    AddressOfName String
  deriving (Eq, Show)

-- | A declaration at file scope, and the line it starts on.
data Item
  = Variable Int Declaration Initializer
  | -- | parameters, then the body; no body is a declaration of a function to come
    Function Int Declaration [Declaration] (Maybe Body)
  deriving (Eq, Show)

-- | A function's body: its variables, then its statements, the variables' initializers
-- first among them, as assignments.
data Body = Body [Declaration] [Statement]
  deriving (Eq, Show)
