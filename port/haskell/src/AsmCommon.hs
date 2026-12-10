-- | Small pieces of assembler state that many modules need: where the next
-- instruction and datum go, parse-error reporting, the current source
-- line, and the @-listing@ events.
--
-- In C these are scattered over instruction.c, data.c, pseudo-op.c,
-- scanner.c and assembler-event.c; collecting them here lets the larger
-- modules depend on them without depending on each other.
module AsmCommon
  ( currentTextLocation,
    currentDataLocation,
    parseError,
    parseWarn,
    erroneousLine,
    sourceLine,
    lineNo,
    statementLineNo,
    statementColumnBegin,
    lastTokenColumnEnd,
    setLineNo,
    fire,
    fixCurrentLabelAddress,
  )
where

import Data.Word (Word32)
import Output (cError)
import State
import Types

-- | Where the next instruction goes (C: @current_text_pc@).
currentTextLocation :: Spim -> IO Word32
currentTextLocation s = do
  k :: Bool <- get (textInKernel s)
  get (if k then nextKernelTextLocation s else nextTextLocation s)

-- | Where the next datum goes (C: @current_data_pc@).
currentDataLocation :: Spim -> IO Word32
currentDataLocation s = do
  k :: Bool <- get (dataInKernel s)
  get (if k then nextKernelDataLocation s else nextDataLocation s)

-- | The scanner's line number (C: @line_no@).
lineNo :: Spim -> IO Int
lineNo s = scanStateLineNo <$> get (scanner s)

-- | The line the statement being parsed starts on (C: @statement_line_no@).
-- AST nodes take their line from it, because the scanner's line number has
-- already moved on once it has read the newline ending the last operand.
statementLineNo :: Spim -> IO Int
statementLineNo s = scanStateStatementLineNo <$> get (scanner s)

-- | The 1-based column of the first token of the statement being parsed
-- (C: @scanner_statement_column_begin@).
statementColumnBegin :: Spim -> IO Int
statementColumnBegin s = scanStateStatementColumnBegin <$> get (scanner s)

-- | The 1-based column just past the last token taken
-- (C: @scanner_last_token_column_end@).
lastTokenColumnEnd :: Spim -> IO Int
lastTokenColumnEnd s = scanStateLastTokenColumnEnd <$> get (scanner s)

setLineNo :: Spim -> Int -> IO ()
setLineNo s n = modify (scanner s) (\st -> st {scanStateLineNo = n})

-- | The line being parsed, for an error message (C: @erroneous_line@).
erroneousLine :: Spim -> IO String
erroneousLine s = do
  st :: ScanState <- get (scanner s)
  pure ("\t  " ++ scanStateSnapshot st ++ "\n")

-- | The line being parsed as "NNN: text", if a token of it has been read
-- (C: @source_line@).
sourceLine :: Spim -> IO (Maybe String)
sourceLine s = do
  st :: ScanState <- get (scanner s)
  pure $
    if scanStateSnapshotSaved st
      then Just (show (scanStateSnapshotLineNo st) ++ ": " ++ scanStateSnapshot st)
      else Nothing

-- | A warning with the line it is about (C: @parse_warn@).
parseWarn :: Spim -> String -> IO ()
parseWarn s message = do
  n :: Int <- lineNo s
  file :: Maybe String <- get (inputFileName s)
  line :: String <- erroneousLine s
  cError ("spim: (parser) " ++ message ++ " on line " ++ show n ++ " of file " ++ maybe "(input)" id file ++ "\n" ++ line)

-- | An error found while assembling (C: @parse_error@, pseudo-op.c).
parseError :: Spim -> String -> IO ()
parseError s message = do
  set (parseErrorOccurred s) True
  modify (parseErrorsSeen s) (+ 1)
  parseWarn s message

-- | Report an event to the @-listing@ observer, if there is one.
fire :: Spim -> AssemblerEvent -> IO ()
fire s ev = do
  observer :: Maybe (AssemblerEvent -> Int -> IO ()) <- get (assemblerObserver s)
  case observer of
    Nothing -> pure ()
    Just f -> lineNo s >>= f ev

-- | Move the labels defined on this line to a new address, when alignment
-- moved the location counter past them (C: @fix_current_label_address@).
fixCurrentLabelAddress :: Spim -> Word32 -> IO ()
fixCurrentLabelAddress s address = do
  ls :: [Label] <- get (thisLineLabels s)
  mapM_ (\l -> set (labelAddress l) address) ls
