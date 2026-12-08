{-# LANGUAGE RecordWildCards #-}
-- the newSpim shape: named do-binds then Rec{..}, with IORefs
module Main (main) where

import Data.IORef (IORef, newIORef, readIORef)

data Machine = Machine {quiet :: IORef Bool, steps :: IORef Int}

newMachine :: IO Machine
newMachine = do
  quiet :: IORef Bool <- newIORef False
  steps :: IORef Int <- newIORef 0
  pure Machine {..}

newMachinePuns :: IO Machine
newMachinePuns = do
  quiet :: IORef Bool <- newIORef True
  steps :: IORef Int <- newIORef 1
  pure Machine {quiet, steps}

main :: IO ()
main = do
  m :: Machine <- newMachine
  n :: Machine <- newMachinePuns
  a :: Bool <- readIORef (quiet m)
  b :: Int <- readIORef (steps n)
  print (a, b)
