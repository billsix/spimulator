{-# LANGUAGE RecordWildCards #-}
-- construction: does .. pick up a TOP-LEVEL binding named like a field?
module Main (main) where

data Opts = Opts {verbose :: Bool, level :: Int}

level' :: Int
level' = 9

mk :: Bool -> Opts
mk verbose = Opts {..}

main :: IO ()
main = print (verbose (mk True)) >> print level'
