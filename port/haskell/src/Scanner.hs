-- | The lexical scanner (C: src/scanner.c).
--
-- The scanner reads one line at a time and cuts it into tokens.  The parser
-- looks up to two tokens ahead ('scannerPeek', 'scannerPeek2') before it
-- takes one ('scannerAdvance').  A word is classified when it is scanned,
-- and the answer depends on the moment: a keyword unless the parser has
-- just asked for an identifier ('scannerForceIdentifier'), a pseudo-op only
-- when pseudo-ops are allowed, a number if it names a constant already
-- defined.  So the look-ahead buffer here works exactly as the C one, to
-- classify every word at the same moment.
--
-- The scanning functions run in @StateT ScanState IO@: the state is the
-- scanner's record, and IO is for printing errors and asking the symbol
-- table about constants.
module Scanner
  ( scannerInitialize,
    scannerStartLine,
    scannerStartStatement,
    scannerForceIdentifier,
    scannerPeek,
    scannerPeek2,
    scannerAdvance,
    scannerPushSource,
    scannerPopSource,
    registerNameToNumber,
  )
where

import CFormat (cStrtod)
import Control.Monad (when)
import Control.Monad.State.Strict (StateT, get, gets, lift, modify', put, runStateT)
import Data.Bits (shiftL, (.|.))
import Data.Char (chr, digitToInt, isAlpha, isAlphaNum, isAscii, isDigit, isHexDigit, ord)
import Data.Int (Int32)
import Data.Word (Word32)
import OpcodeTables
import OpcodeTypes (OpType (..))
import Output (cError)
import State hiding (get, modify)
import State qualified as S
import SymbolTable (labelIsDefined)
import Text.Printf (printf)
import Types (Label (..))

-- $setup
-- >>> machine :: Spim <- newSpim
-- >>> :{
-- let showValue :: TokenValue -> String
--     showValue value = case value of
--       ValueNone -> "no value"
--       ValueInteger number -> show number
--       ValueString text -> show text
--       ValueFloatingPoint number -> show number
-- :}
--
-- >>> :{
-- let printItem :: ScanItem -> IO ()
--     printItem (ScanItem scanned value) = putStrLn (show scanned ++ ", " ++ showValue value)
-- :}
--
-- >>> :{
-- let scanning :: String -> Scan a -> IO a
--     scanning line action = fst <$> runStateT action (initialScanState "") {scanStateLine = line, scanStateRest = line}
-- :}

-- | A scanning action: it reads and changes the 'ScanState' and may do IO
-- (report an error, look a name up in the symbol table).
--
-- >>> runStateT (linePosition :: Scan Int) (initialScanState "") >>= print . fst
-- 0
type Scan a = StateT ScanState IO a

-- | C's character classes, which in the C locale know only ASCII.
--
-- >>> (cDigit '7', cAlpha '\233', cAlnum '_', cXdigit 'f')
-- (True,False,False,True)
cDigit, cAlpha, cAlnum, cXdigit :: Char -> Bool
cDigit c = isAscii c && isDigit c
cAlpha c = isAscii c && isAlpha c
cAlnum c = isAscii c && isAlphaNum c
cXdigit c = isAscii c && isHexDigit c

-- | Start scanning new input (C: @scanner_init@).
--
-- >>> scannerInitialize machine "li $v0, 10\n"
-- >>> scannerAdvance machine
-- TokenOpcode TOKEN_LI_PSEUDO_OP
scannerInitialize :: Spim -> String -> IO ()
scannerInitialize s input = S.set (scanner s) (initialScanState input)

-- | A new statement starts: record its line, and the next token takes a new
-- snapshot of the line.
--
-- >>> scannerInitialize machine "nop\nnop\n"
-- >>> sequence [scannerAdvance machine, scannerAdvance machine]
-- [TokenOpcode TOKEN_NOP_PSEUDO_OP,TokenNewline]
-- >>> scannerStartLine machine
-- >>> scanStateStatementLineNo <$> S.get (scanner machine)
-- 2
scannerStartLine :: Spim -> IO ()
scannerStartLine s = S.modify (scanner s) (\st -> st {scanStateSnapshotSaved = False, scanStateStatementLineNo = scanStateLineNo st, scanStateAtStatementStart = True})

-- | The next token taken starts a statement: after a label definition, so
-- the instruction after it on the line gets its own columns
-- (C: @scanner_start_statement@).
--
-- >>> scannerInitialize machine "loop: nop\n"
-- >>> scannerAdvance machine
-- TokenIdentifier
-- >>> scanStateAtStatementStart <$> S.get (scanner machine)
-- False
-- >>> scannerStartStatement machine
-- >>> scanStateAtStatementStart <$> S.get (scanner machine)
-- True
scannerStartStatement :: Spim -> IO ()
scannerStartStatement s = S.modify (scanner s) (\st -> st {scanStateAtStatementStart = True})

-- | The next word scanned is an identifier even if it is a keyword.
--
-- >>> scannerInitialize machine "add"
-- >>> scannerForceIdentifier machine
-- >>> scannerAdvance machine
-- TokenIdentifier
-- >>> showValue <$> S.get (scanValue machine)
-- "\"add\""
scannerForceIdentifier :: Spim -> IO ()
scannerForceIdentifier s = S.modify (scanner s) (\st -> st {scanStateForceIdentifier = True})

-- | Save the scanner and start on new input (C: @scanner_push_source@).
--
-- >>> scannerInitialize machine "add\n"
-- >>> scannerPushSource machine "sub\n"
-- >>> scannerAdvance machine
-- TokenOpcode TOKEN_SUB_OPCODE
-- >>> scannerPopSource machine
-- >>> scannerAdvance machine
-- TokenOpcode TOKEN_ADD_OPCODE
scannerPushSource :: Spim -> String -> IO ()
scannerPushSource s input = do
  st :: ScanState <- S.get (scanner s)
  S.modify (scannerStack s) (st :)
  scannerInitialize s input

-- | Go back to the saved scanner, if there is one.
--
-- >>> scannerInitialize machine "add\n"
-- >>> scannerPopSource machine
-- >>> scannerAdvance machine
-- TokenOpcode TOKEN_ADD_OPCODE
scannerPopSource :: Spim -> IO ()
scannerPopSource s = do
  stack :: [ScanState] <- S.get (scannerStack s)
  case stack of
    (st : rest) -> S.set (scanner s) st >> S.set (scannerStack s) rest
    [] -> pure ()

-- | Run a scanning action on the machine's scanner.
--
-- >>> scannerInitialize machine "ab"
-- >>> withScanner machine (fillLineBuffer >> nextChar)
-- 'a'
-- >>> withScanner machine nextChar
-- 'b'
withScanner :: Spim -> Scan a -> IO a
withScanner s act = do
  st :: ScanState <- S.get (scanner s)
  (r, st') :: (a, ScanState) <- runStateT act st
  S.set (scanner s) st'
  pure r

-- | Make sure the look-ahead buffer holds at least n tokens.
--
-- >>> scannerInitialize machine "( ) +"
-- >>> withScanner machine (ensureFilled machine 2)
-- >>> length . scanStateTokens <$> S.get (scanner machine)
-- 2
ensureFilled :: Spim -> Int -> Scan ()
ensureFilled s n = do
  toks :: [PositionedItem] <- gets scanStateTokens
  when (length toks < n) $ do
    item :: PositionedItem <- scanOneToken s
    modify' (\st -> st {scanStateTokens = scanStateTokens st ++ [item]})
    ensureFilled s n

-- | The token of a look-ahead slot.
--
-- >>> tokenOf (PositionedItem (ScanItem TokenNewline ValueNone) 1 2)
-- TokenNewline
tokenOf :: PositionedItem -> Token
tokenOf (PositionedItem (ScanItem t _) _ _) = t

-- | The next token, without taking it.
--
-- >>> scannerInitialize machine "( )"
-- >>> scannerPeek machine
-- TokenChar '('
-- >>> scannerAdvance machine
-- TokenChar '('
scannerPeek :: Spim -> IO Token
scannerPeek s = withScanner s $ do
  ensureFilled s 1
  gets (tokenOf . head' . scanStateTokens)

-- | The token after the next.
--
-- >>> scannerInitialize machine "( )"
-- >>> scannerPeek2 machine
-- TokenChar ')'
-- >>> scannerPeek machine
-- TokenChar '('
scannerPeek2 :: Spim -> IO Token
scannerPeek2 s = withScanner s $ do
  ensureFilled s 2
  gets (tokenOf . head' . drop 1 . scanStateTokens)

-- | The first look-ahead slot, or an end-of-input slot for an empty buffer.
--
-- >>> tokenOf (head' [])
-- TokenEOF
head' :: [PositionedItem] -> PositionedItem
head' (x : _) = x
head' [] = PositionedItem (ScanItem TokenEOF ValueNone) 0 0

-- | Take the next token; a token with a value leaves it in 'scanValue'
-- (C: @scanner_advance@).
--
-- >>> scannerInitialize machine "42"
-- >>> scannerAdvance machine
-- TokenInteger
-- >>> showValue <$> S.get (scanValue machine)
-- "42"
-- >>> scannerAdvance machine
-- TokenEOF
scannerAdvance :: Spim -> IO Token
scannerAdvance s = do
  (PositionedItem (ScanItem t v) columnBegin columnEnd :: PositionedItem) <- withScanner s $ do
    ensureFilled s 1
    toks :: [PositionedItem] <- gets scanStateTokens
    modify' (\st -> st {scanStateTokens = drop 1 toks})
    pure (head' toks)
  S.modify (scanner s) (positioned t columnBegin columnEnd)
  case t of
    TokenInteger -> S.set (scanValue s) v
    TokenIdentifier -> S.set (scanValue s) v
    TokenRegister -> S.set (scanValue s) v
    TokenFloatingPointRegister -> S.set (scanValue s) v
    TokenString -> S.set (scanValue s) v
    TokenFloatingPoint -> S.set (scanValue s) v
    _ -> pure ()
  pure t

-- | Record a taken token's columns: a newline or the end of input starts a
-- new statement; the first token of a statement sets its start column.
--
-- >>> let after = positioned TokenInteger 5 7 (initialScanState "") :: ScanState
-- >>> (scanStateStatementColumnBegin after, scanStateLastTokenColumnEnd after, scanStateAtStatementStart after)
-- (5,7,False)
-- >>> scanStateAtStatementStart (positioned TokenNewline 8 9 after)
-- True
positioned :: Token -> Int -> Int -> ScanState -> ScanState
positioned t columnBegin columnEnd st = case t of
  TokenNewline -> st {scanStateAtStatementStart = True}
  TokenEOF -> st {scanStateAtStatementStart = True}
  _
    | scanStateAtStatementStart st ->
        st {scanStateStatementColumnBegin = columnBegin, scanStateAtStatementStart = False, scanStateLastTokenColumnEnd = columnEnd}
    | otherwise -> st {scanStateLastTokenColumnEnd = columnEnd}

-- | Where the scanner is in the current line, 0-based.
--
-- >>> scanning "abc" (nextChar >> linePosition)
-- 1
linePosition :: Scan Int
linePosition = gets (\st -> length (scanStateLine st) - length (scanStateRest st))

-- Characters of the current line.

-- | The next character of the line without taking it; NUL at the line's end.
--
-- >>> scanning "ab" peekChar
-- 'a'
-- >>> scanning "" peekChar
-- '\NUL'
peekChar :: Scan Char
peekChar = gets (\st -> case scanStateRest st of (c : _) -> c; [] -> '\0')

-- | The character after the next; NUL if the line has fewer than two left.
--
-- >>> scanning "ab" peekChar2
-- 'b'
-- >>> scanning "a" peekChar2
-- '\NUL'
peekChar2 :: Scan Char
peekChar2 = gets (\st -> case scanStateRest st of (_ : c : _) -> c; _ -> '\0')

-- | Take the next character of the line; NUL, taking nothing, at its end.
--
-- >>> scanning "ab" (nextChar >> nextChar)
-- 'b'
-- >>> scanning "" nextChar
-- '\NUL'
nextChar :: Scan Char
nextChar = do
  st :: ScanState <- get
  case scanStateRest st of
    (c : rest) -> put st {scanStateRest = rest} >> pure c
    [] -> pure '\0'

-- | Is the line used up?
--
-- >>> scanning "" atLineEnd
-- True
-- >>> scanning "x" atLineEnd
-- False
atLineEnd :: Scan Bool
atLineEnd = gets (null . scanStateRest)

-- | Read the next line into the buffer (C: @fill_line_buf@, using
-- @fgets@ with a 4096-byte buffer: at most 4095 characters, up to and
-- including the newline).  A NUL byte ends the line early, as @strlen@
-- does in C.
--
-- >>> (\state -> (scanStateLine state, scanStateInput state)) . snd <$> runStateT fillLineBuffer (initialScanState "one\ntwo\n")
-- ("one\n","two\n")
-- >>> scanStateAtEof . snd <$> runStateT fillLineBuffer (initialScanState "")
-- True
fillLineBuffer :: Scan ()
fillLineBuffer = do
  st :: ScanState <- get
  if scanStateAtEof st
    then pure ()
    else
      if null (scanStateInput st)
        then put st {scanStateAtEof = True, scanStateLine = "", scanStateRest = ""}
        else do
          let chunk :: String
              rest :: String
              (chunk, rest) = takeLine 4095 (scanStateInput st)
              line :: String
              line = takeWhile (/= '\0') chunk
          put st {scanStateInput = rest, scanStateLine = line, scanStateRest = line}
  where
    takeLine :: Int -> String -> (String, String)
    takeLine 0 r = ([], r)
    takeLine _ [] = ([], [])
    takeLine n (c : r)
      | c == '\n' = ([c], r)
      | otherwise =
          let a :: String
              b :: String
              (a, b) = takeLine (n - 1) r
           in (c : a, b)

-- | Remember the current line for error messages, at its first token.
--
-- >>> scanStateSnapshot . snd <$> runStateT maybeSnapshotLine (initialScanState "") {scanStateLine = "nop\n"}
-- "nop"
maybeSnapshotLine :: Scan ()
maybeSnapshotLine = do
  st :: ScanState <- get
  when (not (scanStateSnapshotSaved st)) $ do
    let line :: String
        line = scanStateLine st
        trimmed :: String
        trimmed = case reverse line of
          '\n' : rest -> reverse rest
          _ -> line
    put st {scanStateSnapshot = trimmed, scanStateSnapshotLineNo = scanStateLineNo st, scanStateSnapshotSaved = True}

-- | Scan one token (C: @scan_one_token@).
--
-- The item comes with the 1-based columns of its first character and of
-- the character after its last.
--
-- >>> scannerInitialize machine "  $t0, 4"
-- >>> PositionedItem item begin end :: PositionedItem <- withScanner machine (scanOneToken machine)
-- >>> printItem item
-- TokenRegister, 8
-- >>> (begin, end)
-- (3,6)
scanOneToken :: Spim -> Scan PositionedItem
scanOneToken s = do
  forceIdentifier :: Bool <- gets scanStateForceIdentifier
  modify' (\st -> st {scanStateForceIdentifier = False})
  found :: Bool <- skipToToken
  start :: Int <- linePosition
  item :: ScanItem <-
    if not found
      then pure (ScanItem TokenEOF ValueNone)
      else haveChar forceIdentifier
  end :: Int <- linePosition
  pure (PositionedItem item (start + 1) (end + 1))
  where
    skipToToken :: Scan Bool
    skipToToken = do
      skipBlanks
      endOfLine :: Bool <- atLineEnd
      if not endOfLine
        then pure True
        else do
          eof :: Bool <- gets scanStateAtEof
          if eof
            then pure False
            else do
              fillLineBuffer
              st :: ScanState <- get
              if scanStateAtEof st && null (scanStateLine st)
                then pure False
                else put st {scanStateSnapshotSaved = False} >> skipToToken
    skipBlanks :: Scan ()
    skipBlanks = do
      c :: Char <- peekChar
      endOfLine :: Bool <- atLineEnd
      if endOfLine
        then pure ()
        else case c of
          _ | c `elem` " \t\r," -> nextChar >> skipBlanks
          '#' -> skipComment >> skipBlanks
          _ -> pure ()
    skipComment :: Scan ()
    skipComment = do
      c :: Char <- peekChar
      if c /= '\0' && c /= '\n' then nextChar >> skipComment else pure ()
    haveChar :: Bool -> Scan ScanItem
    haveChar forceIdentifier = do
      c :: Char <- peekChar
      case c of
        '\n' -> do
          _ <- nextChar
          modify' (\st -> st {scanStateLineNo = scanStateLineNo st + 1})
          pure (ScanItem TokenNewline ValueNone)
        ';' -> nextChar >> pure (ScanItem TokenNewline ValueNone)
        _ -> do
          maybeSnapshotLine
          c2 :: Char <- peekChar2
          if c == '-' && cDigit c2
            then nextChar >> number (-1)
            else
              if cDigit c
                then number 1
                else
                  if c == '_' || c == '.' || cAlpha c
                    then scanIdentifier s forceIdentifier
                    else case c of
                      '$' -> scanRegister s
                      '"' -> scanString
                      '\'' -> scanChar
                      '?' -> nextChar >> pure (ScanItem TokenIdentifier (ValueString "?"))
                      _
                        | c `elem` "*/:()+->=" -> nextChar >> pure (ScanItem (TokenChar c) (ValueInteger (fromIntegral (ord c))))
                        | otherwise -> do
                            _ <- nextChar
                            lift (cError (printf "Unknown character in source: '%c' (0x%02x)\n" c (ord c)))
                            pure (ScanItem TokenNewline ValueNone)
    number :: Int -> Scan ScanItem
    number sign = do
      floatingPointLength :: Int <- gets (floatingPointLiteralLength . scanStateRest)
      if floatingPointLength > 0 then scanFloatingPoint sign floatingPointLength else scanInteger sign

-- | The length of a floating-point literal at the start of the text
-- (@[0-9]+[.][0-9]+([eE][+-]?[0-9]*)?@), or 0 (C: @scan_fp_check@).
--
-- >>> map floatingPointLiteralLength ["1.5", "1.5e-3x", "12", "1."]
-- [3,6,0,0]
floatingPointLiteralLength :: String -> Int
floatingPointLiteralLength text =
  let whole :: String
      r1 :: String
      (whole, r1) = span cDigit text
   in case r1 of
        ('.' : r2)
          | not (null whole) ->
              let frac :: String
                  r3 :: String
                  (frac, r3) = span cDigit r2
               in if null frac
                    then 0
                    else
                      let base :: Int
                          base = length whole + 1 + length frac
                       in case r3 of
                            (e : r4)
                              | e == 'e' || e == 'E' ->
                                  let sgn :: Int
                                      r5 :: String
                                      (sgn, r5) = case r4 of
                                        (p : r) | p == '+' || p == '-' -> (1, r)
                                        _ -> (0, r4)
                                   in base + 1 + sgn + length (takeWhile cDigit r5)
                            _ -> base
        _ -> 0

-- | Take a floating-point literal of the given length; the sign was already
-- taken (C: @scan_fp@).
--
-- >>> scanning "2.5 " (scanFloatingPoint (-1) 3) >>= printItem
-- TokenFloatingPoint, -2.5
scanFloatingPoint :: Int -> Int -> Scan ScanItem
scanFloatingPoint sign byteLength = do
  st :: ScanState <- get
  let lit :: String
      rest :: String
      (lit, rest) = splitAt byteLength (scanStateRest st)
  put st {scanStateRest = rest}
  pure (ScanItem TokenFloatingPoint (ValueFloatingPoint (fromIntegral sign * cStrtod (take 63 lit))))

-- | A decimal or hexadecimal integer, wrapping at 32 bits (C: @scan_int@).
--
-- >>> scanning "0x10" (scanInteger 1) >>= printItem
-- TokenInteger, 16
-- >>> scanning "7" (scanInteger (-1)) >>= printItem
-- TokenInteger, -7
-- >>> scanning "4294967297" (scanInteger 1) >>= printItem
-- TokenInteger, 1
scanInteger :: Int -> Scan ScanItem
scanInteger sign = do
  c :: Char <- peekChar
  c2 :: Char <- peekChar2
  value :: Word32 <-
    if c == '0' && (c2 == 'x' || c2 == 'X')
      then nextChar >> nextChar >> digits cXdigit 16
      else digits cDigit 10
  pure (ScanItem TokenInteger (ValueInteger (fromIntegral (fromIntegral sign * value :: Word32))))
  where
    digits :: (Char -> Bool) -> Word32 -> Scan Word32
    digits ok base = go 0
      where
        go :: Word32 -> StateT ScanState IO Word32
        go acc = do
          d :: Char <- peekChar
          if ok d then nextChar >> go (acc * base + fromIntegral (digitToInt d)) else pure acc

-- | A word: a keyword, a constant's value, or an identifier
-- (C: @scan_identifier@).
--
-- >>> scanning "main:" (scanIdentifier machine False) >>= printItem
-- TokenIdentifier, "main"
-- >>> scanning "add" (scanIdentifier machine False) >>= printItem
-- TokenOpcode TOKEN_ADD_OPCODE, no value
-- >>> scanning "add" (scanIdentifier machine True) >>= printItem
-- TokenIdentifier, "add"
scanIdentifier :: Spim -> Bool -> Scan ScanItem
scanIdentifier s forceIdentifier = do
  st :: ScanState <- get
  let word :: String
      rest :: String
      (word, rest) = span (\c -> c == '_' || c == '.' || cAlnum c) (scanStateRest st)
      ident :: String
      ident = take 255 word
  put st {scanStateRest = rest}
  keyword :: Maybe Token <- if forceIdentifier then pure Nothing else lift (checkKeyword s ident)
  case keyword of
    Just t -> pure (ScanItem t ValueNone)
    Nothing -> constantOrIdentifier s ident

-- | Look a word up in the keyword table (C: @check_keyword@).
--
-- A pseudo-instruction is a keyword only when pseudo-instructions are
-- accepted.
--
-- >>> checkKeyword machine "li"
-- Just (TokenOpcode TOKEN_LI_PSEUDO_OP)
-- >>> checkKeyword machine "main"
-- Nothing
-- >>> S.set (optionAcceptPseudo machine) False
-- >>> checkKeyword machine "li"
-- Nothing
checkKeyword :: Spim -> String -> IO (Maybe Token)
checkKeyword s ident = do
  bare :: Bool <- S.get (optionBare s)
  pseudo :: Bool <- S.get (optionAcceptPseudo s)
  let allowPseudo :: Bool
      allowPseudo = not bare && pseudo
  pure $ case bsearchBy (\e -> compare ident (nvvName e)) keywordTable of
    Nothing -> Nothing
    Just e
      | not allowPseudo && nvvValue2 e == PSEUDO_OP -> Nothing
      | otherwise -> TokenOpcode <$> opcodeOfToken (nvvValue1 e)

-- | A defined constant scans as its number; anything else is an identifier.
--
-- >>> import SymbolTable (lookupLabel)
-- >>> size :: Label <- lookupLabel machine "size"
-- >>> S.set (labelConstant size) True
-- >>> S.set (labelAddress size) 12
-- >>> scanning "" (constantOrIdentifier machine "size") >>= printItem
-- TokenInteger, 12
-- >>> scanning "" (constantOrIdentifier machine "other") >>= printItem
-- TokenIdentifier, "other"
constantOrIdentifier :: Spim -> String -> Scan ScanItem
constantOrIdentifier s ident = do
  ml :: Maybe Label <- lift (labelIsDefined s ident)
  isConstant :: Bool <- lift (maybe (pure False) (S.get . labelConstant) ml)
  case ml of
    Just l | isConstant -> do
      address :: Word32 <- lift (S.get (labelAddress l))
      pure (ScanItem TokenInteger (ValueInteger (fromIntegral address)))
    _ -> pure (ScanItem TokenIdentifier (ValueString ident))

-- | Register names (C: @register_tbl@), sorted for the binary search.
--
-- >>> lookup "sp" registerTable
-- Just 29
registerTable :: [(String, Int)]
registerTable =
  [ ("a0", 4),
    ("a1", 5),
    ("a2", 6),
    ("a3", 7),
    ("at", 1),
    ("fp", 30),
    ("gp", 28),
    ("k0", 26),
    ("k1", 27),
    ("kt0", 26),
    ("kt1", 27),
    ("ra", 31),
    ("s0", 16),
    ("s1", 17),
    ("s2", 18),
    ("s3", 19),
    ("s4", 20),
    ("s5", 21),
    ("s6", 22),
    ("s7", 23),
    ("s8", 30),
    ("sp", 29),
    ("t0", 8),
    ("t1", 9),
    ("t2", 10),
    ("t3", 11),
    ("t4", 12),
    ("t5", 13),
    ("t6", 14),
    ("t7", 15),
    ("t8", 24),
    ("t9", 25),
    ("v0", 2),
    ("v1", 3),
    ("zero", 0)
  ]

-- | A register name to its number: @3@, @f12@, @sp@; -1 if it is none
-- (C: @register_name_to_number@).
--
-- >>> map registerNameToNumber ["3", "31", "f12", "sp", "f32", "bogus"]
-- [3,31,12,29,-1,-1]
registerNameToNumber :: String -> Int
registerNameToNumber name = case name of
  [c1] | cDigit c1 -> atoi name
  [c1, c2] | cDigit c1 && cDigit c2 -> atoi name
  ('f' : c2 : _)
    | cDigit c2 ->
        -- \$f0..$f31 only; the digits are read unbounded, as C's strtol (then
        -- the range test) does, so a long number is not a register.
        let floatingPointRegister :: Integer
            floatingPointRegister = read (takeWhile cDigit (drop 1 name))
         in if floatingPointRegister <= 31 then fromIntegral floatingPointRegister else -1
  _ -> maybe (-1) id (lookup name registerTable)

-- | C's @atoi@ for the digits at the start of a string.
--
-- >>> atoi "42abc"
-- 42
-- >>> atoi "abc"
-- 0
atoi :: String -> Int
atoi string = fromIntegral (foldl (\acc d -> acc * 10 + fromIntegral (digitToInt d)) 0 (takeWhile cDigit string) :: Int32)

-- | A @$@ register (C: @scan_register@).
--
-- >>> scanning "$f12" (scanRegister machine) >>= printItem
-- TokenFloatingPointRegister, 12
-- >>> scanning "$sp" (scanRegister machine) >>= printItem
-- TokenRegister, 29
-- >>> scanning "$fp" (scanRegister machine) >>= printItem
-- TokenRegister, 30
scanRegister :: Spim -> Scan ScanItem
scanRegister s = do
  _ <- nextChar
  st :: ScanState <- get
  let word :: String
      rest :: String
      (word, rest) = span (\c -> c == '_' || c == '.' || c == '$' || cAlnum c) (scanStateRest st)
      name :: String
      name = take 63 word
  put st {scanStateRest = rest}
  let n :: Int
      n = registerNameToNumber name
  case name of
    ('f' : c2 : _) | n /= -1 && c2 /= 'p' -> pure (ScanItem TokenFloatingPointRegister (ValueInteger (fromIntegral n)))
    ['f'] | n /= -1 -> pure (ScanItem TokenFloatingPointRegister (ValueInteger (fromIntegral n)))
    _
      | n >= 0 && n < 32 -> pure (ScanItem TokenRegister (ValueInteger (fromIntegral n)))
      | otherwise -> constantOrIdentifier s name

-- | A string literal, with its escapes decoded (C: @scan_string@).
--
-- >>> scanning "\"hi\\n\" rest" scanString >>= printItem
-- TokenString, "hi\n"
scanString :: Scan ScanItem
scanString = do
  _ <- nextChar
  body :: String <- collect
  c :: Char <- peekChar
  when (c == '"') (() <$ nextChar)
  decoded :: String <- lift (decodeString body)
  pure (ScanItem TokenString (ValueString decoded))
  where
    collect :: StateT ScanState IO String
    collect = do
      c :: Char <- peekChar
      c2 :: Char <- peekChar2
      if c == '\0' || c == '"'
        then pure []
        else
          if c == '\\' && c2 /= '\0'
            then do
              a :: Char <- nextChar
              b :: Char <- nextChar
              (\r -> a : b : r) <$> collect
            else do
              a :: Char <- nextChar
              (a :) <$> collect

-- | Decode @\\n@, @\\t@, @\\\"@, @\\\\@, three-digit octal @\\NNN@ and
-- hexadecimal @\\XHH@ in a string literal (C: @decode_string@).
--
-- >>> decodeString "a\\tb\\101\\X41"
-- "a\tbAA"
--
-- Two backslashes are one, and the letter after them is not part of the escape:
--
-- >>> decodeString "a\\\\nb"
-- "a\\nb"
-- >>> decodeString "\\q"
-- "\\q"
decodeString :: String -> IO String
decodeString string = case string of
  [] -> pure []
  ['\\'] -> pure "\\"
  ('\\' : n : rest) -> case n of
    'n' -> ('\n' :) <$> decodeString rest
    't' -> ('\t' :) <$> decodeString rest
    '"' -> ('"' :) <$> decodeString rest
    '\\' -> ('\\' :) <$> decodeString rest
    _
      | n >= '0' && n <= '3' -> numeric 8 (\c -> c >= '0' && c <= '7') "Bad character in \\ooo construct in string\n" ((ord n - ord '0') `shiftL` 6) 3 rest
      | n == 'X' -> numeric 16 cXdigit "Bad character in \\X construct in string\n" 0 4 rest
      | otherwise -> ('\\' :) <$> decodeString (n : rest)
  (c : rest) -> (c :) <$> decodeString rest
  where
    -- Two more digits after the first; too few characters left and the
    -- backslash is copied as it is.
    numeric :: Int -> (Char -> Bool) -> String -> Int -> Int -> String -> IO String
    numeric base ok message start shiftFirst rest = case rest of
      (c2 : c3 : more) -> do
        b1 :: Int <- digitValue base ok message c2
        b2 :: Int <- digitValue base ok message c3
        let b :: Int
            b = if base == 8 then start + (b1 `shiftL` 3) + b2 else ((start + b1) `shiftL` 4) .|. b2
        _ <- pure shiftFirst
        (chr (b `mod` 256) :) <$> decodeString more
      _ -> ('\\' :) <$> decodeString (drop 1 string)
    digitValue :: Int -> (Char -> Bool) -> String -> Char -> IO Int
    digitValue _ ok message c
      | ok c = pure (digitToInt c)
      | otherwise = cError message >> pure 0

-- | A character literal like @'a'@ or @'\\n'@ (C: @scan_char@).
--
-- >>> scanning "'a'" scanChar >>= printItem
-- TokenInteger, 97
-- >>> scanning "'\\n'" scanChar >>= printItem
-- TokenInteger, 10
scanChar :: Scan ScanItem
scanChar = do
  _ <- nextChar
  c :: Char <- peekChar
  v :: Int <-
    if c == '\\'
      then nextChar >> escapeChar
      else ord <$> nextChar
  q :: Char <- peekChar
  when (q == '\'') (() <$ nextChar)
  pure (ScanItem TokenInteger (ValueInteger (fromIntegral v)))
  where
    escapeChar :: StateT ScanState IO Int
    escapeChar = do
      first :: Char <- nextChar
      case first of
        'a' -> pure 7
        'b' -> pure 8
        'f' -> pure 12
        'n' -> pure 10
        'r' -> pure 13
        't' -> pure 9
        '\\' -> pure 92
        '"' -> pure 34
        '\'' -> pure 39
        _
          | first == 'x' || first == 'X' -> do
              hi :: Char <- peekChar
              lo :: Char <- peekChar2
              let message :: String
                  message = "Bad character in \\X construct in char literal\n"
              h :: Int <- if cXdigit hi then pure (digitToInt hi `shiftL` 4) else lift (cError message) >> pure 0
              l :: Int <- if cXdigit lo then pure (digitToInt lo) else lift (cError message) >> pure 0
              _ <- nextChar
              _ <- nextChar
              pure (h .|. l)
          | otherwise -> do
              lift (cError ("Bad escape character \\" ++ [first] ++ " in char literal\n"))
              pure 0
