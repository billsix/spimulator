-- a local named like a record field, used plainly (no record syntax)
module Main (main) where

data Opts = Opts {verbose :: Bool}

main :: IO ()
main = do
  let verbose :: Int
      verbose = 3
  print verbose
  print (Opts True `seq` ())
