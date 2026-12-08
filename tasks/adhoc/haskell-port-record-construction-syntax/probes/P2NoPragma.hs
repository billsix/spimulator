module Main (main) where

data Opts = Opts {verbose :: Bool, level :: Int}

main :: IO ()
main = do
  let verbose :: Bool
      verbose = True
      level :: Int
      level = 3
  print (level + fromEnum verbose)
  case Opts {..} of Opts {} -> pure ()
