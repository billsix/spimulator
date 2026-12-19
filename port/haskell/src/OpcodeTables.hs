-- | The lookup tables the C engine builds from the opcode table, and the C
-- library search it uses on them.
--
-- The C engine searches sorted tables with @bsearch@ (instruction.c,
-- scanner.c, spim-utils.c).  The name and token tables have one row per key.
-- The decode table (binary encoding -> token) does too: several rows share
-- an encoding (for example @trunc.w.s@ and @suxc1@ are both @0x4600000d@), and
-- the generated 'opcodeDecodeRows' holds the one row each encoding decodes
-- to, already sorted (include/opcodes.tsv's decode column).
module OpcodeTables
  ( NameValueValue (..),
    bsearchBy,
    nameTable,
    iOpcodeTable,
    aOpcodeTable,
    keywordTable,
    lookupByValue,
    opcodeTokenName,
    opcodeTypeOfToken,
    opcodeOfToken,
    findOpcodeType,
  )
where

import Data.Array (Array, bounds, listArray, (!))
import Data.Int (Int32)
import Data.List (sortBy)
import Data.Ord (comparing)
import OpcodeTypes (OpType (..))
import Opcodes

-- | C's @name_val_val@: a string and two integers.
--
-- >>> let entry = NameValueValue {nvvName = "add", nvvValue1 = 308, nvvValue2 = 0x20} :: NameValueValue Int32
-- >>> (nvvName entry, nvvValue1 entry, nvvValue2 entry)
-- ("add",308,32)
data NameValueValue a = NameValueValue
  { -- | the mnemonic
    nvvName :: String,
    -- | the key the table is searched by, except in 'keywordTable'
    nvvValue1 :: Int,
    -- | what the key maps to
    nvvValue2 :: a
  }

-- | glibc's @bsearch@: halve the range [l, u) until the middle element
-- compares equal.  The comparison is "key versus element".
--
-- >>> let squares = listArray (0, 4) [0, 1, 4, 9, 16] :: Array Int Int
-- >>> bsearchBy (compare 9) squares
-- Just 9
-- >>> bsearchBy (compare 10) squares
-- Nothing
bsearchBy :: forall e. (e -> Ordering) -> Array Int e -> Maybe e
bsearchBy cmp array = go lo (hi + 1)
  where
    lo :: Int
    hi :: Int
    (lo, hi) = bounds array
    go :: Int -> Int -> Maybe e
    go l u
      | l >= u = Nothing
      | otherwise =
          let index :: Int
              index = (l + u) `quot` 2
              e :: e
              e = array ! index
           in case cmp e of
                LT -> go l index
                GT -> go (index + 1) u
                EQ -> Just e

-- | Turn a list into a zero-based array.
--
-- >>> toArray "abc"
-- array (0,2) [(0,'a'),(1,'b'),(2,'c')]
toArray :: [e] -> Array Int e
toArray xs = listArray (0, length xs - 1) xs

-- | Sort on the first value (the keys of these tables are unique).
--
-- >>> let entries = [NameValueValue {nvvName = "b", nvvValue1 = 2, nvvValue2 = ()}, NameValueValue {nvvName = "a", nvvValue1 = 1, nvvValue2 = ()}] :: [NameValueValue ()]
-- >>> fmap nvvName (sortedOnValue1 entries)
-- array (0,1) [(0,"a"),(1,"b")]
sortedOnValue1 :: [NameValueValue a] -> Array Int (NameValueValue a)
sortedOnValue1 = toArray . sortBy (comparing nvvValue1)

-- | token -> (mnemonic, operand type)  (C: @name_tbl@).
--
-- >>> fmap nvvName (lookupByValue nameTable (opcodeToken TOKEN_ADD_OPCODE))
-- Just "add"
nameTable :: Array Int (NameValueValue OpType)
nameTable =
  sortedOnValue1
    [NameValueValue {nvvName = rowName r, nvvValue1 = opcodeToken (rowOpcode r), nvvValue2 = rowType r} | r <- opcodeRows]

-- | token -> binary opcode  (C: @i_opcode_tbl@).
--
-- >>> fmap nvvValue2 (lookupByValue iOpcodeTable (opcodeToken TOKEN_ADD_OPCODE))
-- Just 32
iOpcodeTable :: Array Int (NameValueValue Int32)
iOpcodeTable =
  sortedOnValue1
    [NameValueValue {nvvName = rowName r, nvvValue1 = opcodeToken (rowOpcode r), nvvValue2 = rowEncoding r} | r <- opcodeRows]

-- | binary opcode -> token  (C: @a_opcode_tbl@).
--
-- >>> fmap nvvValue2 (lookupByValue aOpcodeTable 0x20) == Just (opcodeToken TOKEN_ADD_OPCODE)
-- True
aOpcodeTable :: Array Int (NameValueValue Int)
aOpcodeTable =
  toArray
    [ NameValueValue {nvvName = rowName r, nvvValue1 = fromIntegral (rowEncoding r), nvvValue2 = opcodeToken (rowOpcode r)}
    | r <- opcodeDecodeRows
    ]

-- | mnemonic -> (token, operand type), in file order, which the C
-- scanner searches by name (C: @keyword_tbl@).
--
-- >>> nvvName (keywordTable ! 0)
-- ".alias"
-- >>> nvvValue1 (keywordTable ! 0) == firstOpcodeToken
-- True
keywordTable :: Array Int (NameValueValue OpType)
keywordTable =
  toArray
    [NameValueValue {nvvName = rowName r, nvvValue1 = opcodeToken (rowOpcode r), nvvValue2 = rowType r} | r <- opcodeRows]

-- | C's @map_int_to_name_val_val@.
--
-- >>> fmap nvvName (lookupByValue nameTable 0)
-- Nothing
lookupByValue :: Array Int (NameValueValue a) -> Int -> Maybe (NameValueValue a)
lookupByValue table k = bsearchBy (\e -> compare k (nvvValue1 e)) table

-- | The mnemonic of a token, or @<unknown>@ (C: @op_token_name@).
--
-- >>> opcodeTokenName (opcodeToken TOKEN_SYSCALL_OPCODE)
-- "syscall"
-- >>> opcodeTokenName 0
-- "<unknown>"
opcodeTokenName :: Int -> String
opcodeTokenName t = maybe "<unknown>" nvvName (lookupByValue nameTable t)

-- | The operand type of a token, if it is an opcode token.
--
-- >>> opcodeTypeOfToken (opcodeToken TOKEN_JR_OPCODE)
-- Just SOURCE_REGISTER_INSTRUCTION
-- >>> opcodeTypeOfToken 0
-- Nothing
opcodeTypeOfToken :: Int -> Maybe OpType
opcodeTypeOfToken t = nvvValue2 <$> lookupByValue nameTable t

-- | The 'Opcode' constructor of a token number, if there is one.
--
-- >>> opcodeOfToken firstOpcodeToken
-- Just TOKEN_ALIAS_DIRECTIVE
-- >>> opcodeOfToken (firstOpcodeToken - 1)
-- Nothing
opcodeOfToken :: Int -> Maybe Opcode
opcodeOfToken t
  | t >= firstOpcodeToken && t - firstOpcodeToken <= fromEnum (maxBound :: Opcode) =
      Just (toEnum (t - firstOpcodeToken))
  | otherwise = Nothing

-- | The parser's linear search of the table (C: @find_op_type@).
--
-- >>> findOpcodeType TOKEN_LW_OPCODE
-- TARGET_REGISTER_ADDRESS_INSTRUCTION
findOpcodeType :: Opcode -> OpType
findOpcodeType op = rowType (opcodeRowArray ! fromEnum op)

-- | 'opcodeRows' as an array indexed by 'fromEnum' of the 'Opcode'.
--
-- >>> rowName (opcodeRowArray ! fromEnum TOKEN_ADD_OPCODE)
-- "add"
opcodeRowArray :: Array Int OpRow
opcodeRowArray = toArray opcodeRows
