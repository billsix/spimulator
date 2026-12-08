-- No pragma: are NamedFieldPuns on by default (GHC2021)?
module Main (main) where

data Opts = Opts {verbose :: Bool, level :: Int}

describe :: Opts -> String
describe Opts {verbose, level} = show verbose ++ show level

main :: IO ()
main = do
  let verbose :: Bool
      verbose = True
  putStrLn (describe Opts {verbose, level = 3})
