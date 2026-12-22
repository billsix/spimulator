-- | The teaching mode: what the narration reads from an assembly file's
-- text that the assembler does not keep (C: src/explain-source.c).
--
-- Each registered file is scanned once, line by line.  A line is blank, a
-- full-line comment, or code; code may define labels and may hold an
-- instruction (anything that is not a directive).  The scan keeps, for
-- each line, the heading, label and routine an instruction on that line
-- would have, and it collects the rows of every SYMBOL TABLE block: a
-- routine's (@SYMBOL TABLE (routine: NAME@) and the file-scope data's
-- (@SYMBOL TABLE (global)@).
-- Text is bytes, one 'Char' each, as everywhere in this port.
module ExplainSource
  ( Files,
    explainSourceReset,
    explainSourceSetStartup,
    explainSourceRegister,
    explainSourceCurrent,
    scanSource,
    sourceIsStartup,
    sourceTextOf,
    sourceHeading,
    sourceLabel,
    sourceRoutine,
    sourceVariable,
    isNameCharacter,
  )
where

import Control.Applicative ((<|>))
import Data.Array (bounds, listArray, (!))
import Data.Char (isAlphaNum, isAscii)
import Data.List (find, isInfixOf, isPrefixOf, isSuffixOf)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust, isNothing)
import ExplainTypes
import State

-- $setup
-- >>> :{
-- let source :: String
--     source = unlines
--       [ "  .text",
--         "  .globl main",
--         "main:",
--         "# SYMBOL TABLE (routine: main)",
--         "#  C variable | location",
--         "#  sum        | -8($fp)",
--         "#  n          | -",
--         "",
--         "# int sum = 0;",
--         "  sw $zero, -8($fp)",
--         "loop:",
--         "  jr $ra"
--       ]
--     files :: Files
--     files = Map.fromList [(1, scanSource 1 False source)]
-- :}

-- | The scanned files, by index from 1.
type Files = Map Int SourceFile

-- | The routine of a @SYMBOL TABLE (global)@ block's rows: the file-scope
-- data, named in every routine.  No label has parentheses, so it is never
-- a routine's name.
globalTable :: String
globalTable = "(global)"

-- | Forget every registered file (C: @explain_source_reset@).
explainSourceReset :: Spim -> IO ()
explainSourceReset s = modify (teaching s) (\t -> t {teachingFiles = Map.empty})

-- | Files registered from now on are startup files, or the user's own
-- (C: @explain_source_set_startup@).
explainSourceSetStartup :: Spim -> Bool -> IO ()
explainSourceSetStartup s startup = modify (teaching s) (\t -> t {teachingRegisteringStartup = startup})

-- | Register the text as the file the assembler reads next
-- (C: @explain_source_register@).
explainSourceRegister :: Spim -> String -> IO ()
explainSourceRegister s text = modify (teaching s) $ \t ->
  let index :: Int
      index = Map.size (teachingFiles t) + 1
   in t {teachingFiles = Map.insert index (scanSource index (teachingRegisteringStartup t) text) (teachingFiles t)}

-- | The index of the file being assembled; 0 before any file is registered
-- (C: @explain_source_current@).
explainSourceCurrent :: Spim -> IO Int
explainSourceCurrent s = Map.size . teachingFiles <$> get (teaching s)

-- | A byte of a name: an ASCII letter or digit, @_@, @.@ or @$@
-- (C: @is_name_character@).
--
-- >>> map isNameCharacter "a_.$:"
-- [True,True,True,True,False]
isNameCharacter :: Char -> Bool
isNameCharacter c = (isAscii c && isAlphaNum c) || c `elem` "_.$"

-- | Space, tab or carriage return.
isBlank :: Char -> Bool
isBlank c = c == ' ' || c == '\t' || c == '\r'

-- | The lines a C loop over the text visits: every line, but not the empty
-- one after a final newline.
--
-- >>> visitedLines "a\nb\n"
-- ["a","b"]
-- >>> visitedLines ""
-- []
visitedLines :: String -> [String]
visitedLines text = if null (last pieces) then init pieces else pieces
  where
    pieces :: [String]
    pieces = splitLines text
    splitLines :: String -> [String]
    splitLines string = case break (== '\n') string of
      (line, _ : rest) -> line : splitLines rest
      (line, []) -> [line]

-- | The text after the labels a code line defines.
afterLabels :: String -> String
afterLabels line = case span isNameCharacter line of
  (_ : _, ':' : rest) -> afterLabels (dropWhile isBlank rest)
  _ -> line

-- | The names the file declares @.globl@ or calls with @jal@, in order
-- (C: @routine_names@).
--
-- >>> routineNames ["  .globl main", "  jal total", "x: jal $t0", "  jal total"]
-- ["main","total"]
routineNames :: [String] -> [String]
routineNames = foldl add []
  where
    add :: [String] -> String -> [String]
    add names line =
      let word :: String
          word = afterLabels (dropWhile isBlank line)
          keyword :: String
          keyword = takeWhile isNameCharacter word
          name :: String
          name = takeWhile isNameCharacter (dropWhile isBlank (dropWhile isNameCharacter word))
       in if keyword `elem` [".globl", "jal"] && not (null name) && take 1 name /= "$" && name `notElem` names
            then names ++ [name]
            else names

-- | A full-line comment without its marker and decoration: the leading
-- @#@s, spaces and dashes, and the trailing spaces and dashes
-- (C: @comment_body@).
--
-- >>> commentBody "# -- int sum = 0; --"
-- "int sum = 0;"
commentBody :: String -> String
commentBody = reverse . dropWhile decoration . reverse . dropWhile (\c -> c == '#' || decoration c)
  where
    decoration :: Char -> Bool
    decoration c = c `elem` " \t-\r"

-- | One @|@-separated field of a table row, trimmed; "" when the row has
-- no such field (C: @table_field@).
--
-- >>> tableField "#  sum   | -8($fp) " 1
-- "-8($fp)"
-- >>> tableField "#  sum   | -8($fp) " 0
-- "sum"
tableField :: String -> Int -> String
tableField line field = case drop field (splitBars line) of
  piece : _ -> reverse (dropWhile (`elem` " \t\r") (reverse (dropWhile (`elem` " \t#") piece)))
  [] -> ""
  where
    splitBars :: String -> [String]
    splitBars string = case break (== '|') string of
      (piece, _ : rest) -> piece : splitBars rest
      (piece, []) -> [piece]

-- | A row's location with a trailing @(.data)@ dropped: @buf (.data)@ is
-- the label @buf@, the operand a load or store writes.
--
-- >>> (withoutDataSuffix "buf(.data)", withoutDataSuffix "(.data)")
-- ("buf","(.data)")
withoutDataSuffix :: String -> String
withoutDataSuffix location
  | length location > length suffix && suffix `isSuffixOf` location = take (length location - length suffix) location
  | otherwise = location
  where
    suffix :: String
    suffix = "(.data)"

-- | The SYMBOL TABLE row on a comment line, for a routine; Nothing for a
-- header row, a rule, or a row whose variable lives only in a register
-- (C: @add_symbol_row@).
--
-- >>> fmap symbolRowLocation (symbolRow "main" "#  sum | -8 ($fp)")
-- Just "-8($fp)"
-- >>> fmap symbolRowLocation (symbolRow "main" "#  n | -")
-- Nothing
symbolRow :: String -> String -> Maybe SymbolRow
symbolRow routine line
  | null name || name == "C variable" || not hasLocation = Nothing
  | otherwise = Just SymbolRow {symbolRowRoutine = routine, symbolRowLocation = withoutDataSuffix (filter (`notElem` " \t") location), symbolRowName = name}
  where
    name :: String
    name = tableField line 0
    location :: String
    location = tableField line 1
    hasLocation :: Bool
    hasLocation = case location of
      c : rest -> isNameCharacter c || c == '(' || (c == '-' && not (null rest))
      [] -> False

-- | What the scan carries from line to line.
data Scan = Scan
  { scanHeading :: Maybe String,
    scanHeadingLine :: Int,
    scanRunFirst :: Maybe String,
    scanRunFirstLine :: Int,
    scanRunIsAboveLabel :: Bool,
    scanPendingLabel :: Maybe Kept,
    scanRoutine :: Maybe Kept,
    scanTableRoutine :: Maybe String,
    scanSerial :: Int,
    scanRows :: [SymbolRow],
    scanRecords :: [(Int, SourceLine)]
  }

-- | Scan one file's text: the file's index, whether it is a startup file,
-- and its bytes (the body of C's @explain_source_register@).
--
-- >>> sourceLineHeading (sourceFileLines (scanSource 1 False "# total = 0;\n  li $t0, 0\n") ! 2)
-- Just "total = 0;"
scanSource :: Int -> Bool -> String -> SourceFile
scanSource index startup text =
  SourceFile
    { sourceFileStartup = startup,
      sourceFileLines = listArray (1, lineCount) [Map.findWithDefault emptySourceLine n records | n <- [1 .. lineCount]],
      sourceFileRows = scanRows final
    }
  where
    lineCount :: Int
    lineCount = 1 + length (filter (== '\n') text)
    -- A later record of a line replaces an earlier one.
    records :: Map Int SourceLine
    records = Map.fromList (reverse (scanRecords final))
    visited :: [String]
    visited = visitedLines text
    routines :: [String]
    routines = routineNames visited
    final :: Scan
    final = foldl scanLine start (zip [1 ..] visited)
    start :: Scan
    start =
      Scan
        { scanHeading = Nothing,
          scanHeadingLine = 0,
          scanRunFirst = Nothing,
          scanRunFirstLine = 0,
          scanRunIsAboveLabel = False,
          scanPendingLabel = Nothing,
          scanRoutine = Nothing,
          scanTableRoutine = Nothing,
          scanSerial = 0,
          scanRows = [],
          scanRecords = []
        }
    textOnly :: String -> SourceLine
    textOnly line = emptySourceLine {sourceLineText = Just line}
    scanLine :: Scan -> (Int, String) -> Scan
    scanLine st (number, line) =
      let rest :: String
          rest = dropWhile isBlank line
          withText :: Scan
          withText = st {scanRecords = (number, textOnly line) : scanRecords st}
       in case rest of
            [] -> withText {scanRunFirst = Nothing, scanTableRoutine = Nothing}
            '#' : _ -> commentLine withText number rest
            _ -> codeLine withText {scanTableRoutine = Nothing} number line rest
    commentLine :: Scan -> Int -> String -> Scan
    commentLine st number rest =
      let body :: String
          body = commentBody rest
          -- The body from its start to the end of the line, untrimmed.
          bodyToEnd :: String
          bodyToEnd = dropWhile (`elem` "# \t-\r") rest
          mark :: String
          mark = "SYMBOL TABLE (routine:"
          found :: Maybe String
          found = if length body >= length mark then search bodyToEnd else Nothing
          search :: String -> Maybe String
          search string
            | mark `isPrefixOf` string = Just (drop (length mark) string)
            | null string = Nothing
            | otherwise = search (drop 1 string)
          st1 :: Scan
          st1 = case found of
            Just after -> st {scanTableRoutine = Just (takeWhile isNameCharacter (dropWhile isBlank after))}
            Nothing | isGlobal -> st {scanTableRoutine = Just globalTable}
            Nothing -> case scanTableRoutine st of
              Just routine
                | '|' `elem` rest -> st {scanRows = maybe (scanRows st) (: scanRows st) (symbolRow routine rest)}
                | null body && length rest > 20 -> st {scanTableRoutine = Nothing}
              _ -> st
          globalMark :: String
          globalMark = "SYMBOL TABLE (global)"
          isGlobal :: Bool
          isGlobal = length body >= length globalMark && globalMark `isInfixOf` bodyToEnd
          isMarker :: Bool
          isMarker = "doc-region-" `isPrefixOf` body
       in case scanTableRoutine st1 of
            Just _ -> st1 {scanRunFirst = Nothing}
            Nothing
              | isMarker -> st1
              | (isNothing (scanRunFirst st1) || scanRunIsAboveLabel st1) && not (null body) ->
                  st1 {scanRunFirst = Just body, scanRunFirstLine = number, scanRunIsAboveLabel = False}
              | otherwise -> st1
    codeLine :: Scan -> Int -> String -> String -> Scan
    codeLine st number line rest = case span isNameCharacter rest of
      (name@(_ : _), ':' : more) ->
        let label :: Kept
            label = Kept {keptFile = index, keptSerial = scanSerial st, keptText = name}
            st1 :: Scan
            st1 =
              st
                { scanSerial = scanSerial st + 1,
                  scanPendingLabel = scanPendingLabel st <|> Just label,
                  scanRoutine = if name `elem` routines then Just label else scanRoutine st,
                  scanHeading = Nothing,
                  scanHeadingLine = 0
                }
         in codeLine st1 number line (dropWhile isBlank more)
      _ -> case rest of
        c : _
          | c /= '#' && c /= '.' ->
              let heading :: Maybe String
                  heading = scanRunFirst st <|> scanHeading st
                  headingLine :: Int
                  headingLine = maybe (scanHeadingLine st) (const (scanRunFirstLine st)) (scanRunFirst st)
                  record :: SourceLine
                  record =
                    SourceLine
                      { sourceLineHeading = heading,
                        sourceLineHeadingLine = headingLine,
                        sourceLineLabel = scanPendingLabel st,
                        sourceLineRoutine = scanRoutine st,
                        sourceLineText = Just line
                      }
               in st
                    { scanHeading = heading,
                      scanHeadingLine = headingLine,
                      scanRecords = (number, record) : scanRecords st,
                      scanPendingLabel = Nothing,
                      scanRunFirst = Nothing
                    }
          | c == '.' -> st {scanPendingLabel = Nothing, scanRunFirst = Nothing}
        _ -> st {scanRunIsAboveLabel = isJust (scanRunFirst st)}

-- | The record of a line of a file, if there is such a line
-- (C: @record_of@).
recordOf :: Files -> Int -> Int -> Maybe SourceLine
recordOf files file line = do
  source :: SourceFile <- Map.lookup file files
  let range :: (Int, Int)
      range = bounds (sourceFileLines source)
  if line < fst range || line > snd range then Nothing else Just (sourceFileLines source ! line)

-- | True when the file is a startup file (C: @explain_source_is_startup@).
--
-- >>> sourceIsStartup files 1
-- False
sourceIsStartup :: Files -> Int -> Bool
sourceIsStartup files file = maybe False sourceFileStartup (Map.lookup file files)

-- | A line's text, without its newline (C: @explain_source_line_text@).
--
-- >>> sourceTextOf files 2 10
-- Nothing
-- >>> sourceTextOf files 1 10
-- Just "  sw $zero, -8($fp)"
sourceTextOf :: Files -> Int -> Int -> Maybe String
sourceTextOf files file line = recordOf files file line >>= sourceLineText

-- | The heading of the group a line belongs to, and that comment's line
-- number (C: @explain_source_heading@).
--
-- >>> sourceHeading files 1 10
-- (Just "int sum = 0;",9)
sourceHeading :: Files -> Int -> Int -> (Maybe String, Int)
sourceHeading files file line = case recordOf files file line of
  Just record -> (sourceLineHeading record, sourceLineHeadingLine record)
  Nothing -> (Nothing, 0)

-- | The label defined on a line or on the label-only lines directly above
-- it (C: @explain_source_label@).
--
-- >>> fmap keptText (sourceLabel files 1 12)
-- Just "loop"
sourceLabel :: Files -> Int -> Int -> Maybe Kept
sourceLabel files file line = recordOf files file line >>= sourceLineLabel

-- | The routine a line belongs to (C: @explain_source_routine@).
--
-- >>> fmap keptText (sourceRoutine files 1 12)
-- Just "main"
sourceRoutine :: Files -> Int -> Int -> Maybe Kept
sourceRoutine files file line = recordOf files file line >>= sourceLineRoutine

-- | The C variable the SYMBOL TABLE of a line's routine gives for an
-- operand, compared without spaces, else the one the file's
-- @SYMBOL TABLE (global)@ gives (C: @explain_source_variable@).
--
-- >>> sourceVariable files 1 10 "-8( $fp)"
-- Just "sum"
-- >>> sourceVariable files 1 10 "-4($fp)"
-- Nothing
-- >>> :{
-- let globals :: Files
--     globals =
--       Map.fromList
--         [ ( 1,
--             scanSource 1 False $
--               unlines
--                 [ "  .globl main",
--                   "# SYMBOL TABLE (global)",
--                   "#  total | total",
--                   "#  n     | n",
--                   "",
--                   "# SYMBOL TABLE (routine: main)",
--                   "#  m     | n",
--                   "",
--                   "main: lw $t0, total"
--                 ]
--           )
--         ]
-- :}
--
-- >>> (sourceVariable globals 1 9 "total", sourceVariable globals 1 9 "n")
-- (Just "total",Just "m")
sourceVariable :: Files -> Int -> Int -> String -> Maybe String
sourceVariable files file line operand = do
  record :: SourceLine <- recordOf files file line
  source :: SourceFile <- Map.lookup file files
  let compact :: String
      compact = take 63 (filter (`notElem` " \t") operand)
      rowOf :: String -> Maybe SymbolRow
      rowOf table = find (\row -> symbolRowRoutine row == table && symbolRowLocation row == compact) (sourceFileRows source)
  -- A row of the routine's own table wins over a row of the global one.
  symbolRowName <$> ((sourceLineRoutine record >>= rowOf . keptText) <|> rowOf globalTable)
