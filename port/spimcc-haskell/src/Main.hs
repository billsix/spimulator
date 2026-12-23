-- | spimcc-haskell: a SpimC program on standard input, MIPS assembly for spimulator on
-- standard output.  A program outside the language gives one line, naming the source line,
-- and exit status 1.
module Main (main) where

import Generate (generate)
import Parser (parseProgram)
import System.Exit (exitFailure)
import System.IO (hSetBinaryMode, stdin, stdout)

main :: IO ()
main = do
  -- a byte is a Char, so a string's bytes are the source's, whatever its encoding
  hSetBinaryMode stdin True
  hSetBinaryMode stdout True
  source :: String <- getContents
  case parseProgram source >>= generate of
    Right assembly -> putStr assembly
    Left (line, message) -> do
      putStrLn ("spimcc: line " ++ show line ++ ": " ++ message)
      exitFailure
