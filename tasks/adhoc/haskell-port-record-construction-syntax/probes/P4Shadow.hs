{-# LANGUAGE RecordWildCards #-}
-- pattern: fields brought in by .. vs a top-level name, a local, and unused fields
module Main (main) where

data Opts = Opts {verbose :: Bool, level :: Int, name :: String}

describe :: Opts -> String
describe Opts {..} = show verbose ++ show level

partial :: Opts -> Int -> Int
partial Opts {..} n = n + level
  where
    -- a where-binding named like a field
    verbose :: Int
    verbose = 2

unusedAll :: Opts -> Int
unusedAll Opts {..} = 1

main :: IO ()
main = putStrLn (describe (Opts True 1 "x")) >> print (partial (Opts True 1 "x") 1 + unusedAll (Opts False 0 ""))
