{-# LANGUAGE RecordWildCards #-}
-- construction: one field has no binding in scope
module Main (main) where

data Opts = Opts {verbose :: Bool, level :: Int}

main :: IO ()
main = do
  let verbose :: Bool
      verbose = True
  case Opts {..} of Opts {verbose = v} -> print v
