{-# LANGUAGE ForeignFunctionInterface #-}

-- | Writing to the console and reporting errors (C: the IO part of spim.c).
--
-- Text in the engine is a 'String' whose characters are bytes (0..255): the
-- C engine handles bytes, not Unicode, and so does this port.  Output goes
-- out byte for byte, and is flushed after every write, as the C engine's
-- @write_output@ does, so that it interleaves with the program's own
-- @write@ system calls in the same order.
--
-- Console input is read straight from file descriptor 0 one byte at a
-- time, with the C library's @read@, exactly as the C engine does; that
-- way no input is held in a buffer where a later reader could not see it.
module Output
  ( SpimJump (..),
    writeOut,
    writeError,
    cError,
    runError,
    fatalError,
    exitSpim,
    readByte,
    setupHandles,
    cRead,
    cWrite,
    cOpen,
    cClose,
  )
where

import Control.Exception (Exception, throwIO)
import Data.ByteString.Char8 qualified as B
import Data.Word (Word8)
import Foreign.C.String (CString)
import Foreign.C.Types (CInt (..), CSize (..))
import Foreign.Marshal.Alloc (alloca)
import Foreign.Ptr (Ptr, castPtr)
import Foreign.Storable (peek)
import System.Exit (ExitCode (..), exitWith)
import System.IO (BufferMode (..), Handle, hFlush, hSetBinaryMode, hSetBuffering, stderr, stdin, stdout)
import System.Posix.Signals (Handler (Default), installHandler, sigPIPE)

-- | The C library's @read@.
foreign import ccall safe "read" c_read :: CInt -> Ptr Word8 -> CSize -> IO CInt

-- | The C library's @write@.
foreign import ccall safe "write" c_write :: CInt -> Ptr Word8 -> CSize -> IO CInt

-- | The C library's @open@.
foreign import ccall safe "open" c_open :: CString -> CInt -> CInt -> IO CInt

-- | The C library's @close@.
foreign import ccall safe "close" c_close :: CInt -> IO CInt

-- | The C library's @read@, @write@, @open@ and @close@, for the
-- program's file system calls.  Each returns -1 when the call fails.
--
-- >>> import Foreign.Ptr (nullPtr)
-- >>> cRead (-1) nullPtr 0
-- -1
cRead :: CInt -> Ptr Word8 -> CSize -> IO CInt
cRead = c_read

-- | 'cRead' for @write@.
--
-- >>> import Foreign.Marshal.Array (withArrayLen)
-- >>> withArrayLen [104, 105, 10] (\count bytes -> cWrite 1 bytes (fromIntegral count))
-- hi
-- 3
cWrite :: CInt -> Ptr Word8 -> CSize -> IO CInt
cWrite = c_write

-- | 'cRead' for @open@.
--
-- >>> import Foreign.C.String (withCString)
-- >>> withCString "/nonexistent/file" (\path -> cOpen path 0 0)
-- -1
cOpen :: CString -> CInt -> CInt -> IO CInt
cOpen = c_open

-- | 'cRead' for @close@.
--
-- >>> cClose (-1)
-- -1
cClose :: CInt -> IO CInt
cClose = c_close

-- | The C engine leaves the top level with @longjmp@ after a run-time
-- error; this port throws 'RunErrorJump' and catches it where C calls
-- @setjmp@.
--
-- >>> import Control.Exception (try)
-- >>> result :: Either SpimJump () <- try (runError "spim: bad address\n")
-- spim: bad address
-- >>> result
-- Left RunErrorJump
data SpimJump
  = -- | a run-time error was reported; go back to the top level
    RunErrorJump
  deriving (Show)

-- | 'SpimJump' is thrown with 'throwIO' and caught with 'Control.Exception.try'.
instance Exception SpimJump

-- | Make the standard handles carry bytes, not Unicode, and give SIGPIPE its
-- default action: the GHC runtime ignores it, but C does not, so
-- @spimulator ... | head@ ends the simulator when head exits (exit 141).
setupHandles :: IO ()
setupHandles = do
  mapM_ (`hSetBinaryMode` True) [stdin, stdout, stderr]
  hSetBuffering stdout (BlockBuffering Nothing)
  hSetBuffering stderr NoBuffering
  _ <- installHandler sigPIPE Default Nothing
  pure ()

-- | Write text to a handle.  Standard output and standard error are written
-- straight to file descriptors 1 and 2 with @write(2)@, unbuffered, as each
-- call was flushed anyway: a write to a descriptor the program closed
-- (syscall 16) then fails and is dropped, as C's stdio drops it, instead of
-- raising.  Other handles (the listing file) go through the handle.
--
-- >>> put stdout "to the console\n"
-- to the console
-- >>> put stderr "to the messages\n"
-- to the messages
put :: Handle -> String -> IO ()
put h text
  | h == stdout = writeFd 1 (B.pack text)
  | h == stderr = writeFd 2 (B.pack text)
  | otherwise = B.hPut h (B.pack text) >> hFlush h

-- | Write all of the bytes to a file descriptor; stop at the first failed write.
--
-- >>> writeFd 1 (B.pack "bytes\n")
-- bytes
-- >>> writeFd (-1) (B.pack "dropped\n")
writeFd :: CInt -> B.ByteString -> IO ()
writeFd fd bytes
  | B.null bytes = pure ()
  | otherwise = do
      n :: CInt <- B.useAsCStringLen bytes $ \(p, byteLength) -> c_write fd (castPtr p) (fromIntegral byteLength)
      if n <= 0
        then pure ()
        else writeFd fd (B.drop (fromIntegral n) bytes)

-- | Write to the program's console (C: @write_output(console_out, ...)@).
--
-- >>> writeOut "Hello World\n"
-- Hello World
writeOut :: String -> IO ()
writeOut = put stdout

-- | Write a message to stderr (C: @write_output(message_out, ...)@).
--
-- >>> writeError "spim: a message\n"
-- spim: a message
writeError :: String -> IO ()
writeError = put stderr

-- | C's @error@: a message on stderr.
--
-- >>> cError "spim: (parser) syntax error\n"
-- spim: (parser) syntax error
cError :: String -> IO ()
cError = writeError

-- | C's @run_error@: print the message, then return to the top level.
--
-- >>> runError "Attempt to execute non-instruction at 0x00400000\n" :: IO ()
-- Attempt to execute non-instruction at 0x00400000
-- *** Exception: RunErrorJump
runError :: String -> IO a
runError message = writeError message >> throwIO RunErrorJump

-- | C's @fatal_error@: print the message and exit with status 255
-- (C's @exit(-1)@).
--
-- >>> fatalError "Cannot open file\n" :: IO ()
-- Cannot open file
-- *** Exception: ExitFailure 255
fatalError :: String -> IO a
fatalError message = writeError message >> exitSpim 255

-- | Exit the process with a C-style status (only the low 8 bits count).
--
-- >>> exitSpim 3 :: IO ()
-- *** Exception: ExitFailure 3
-- >>> exitSpim 256 :: IO ()
-- *** Exception: ExitSuccess
-- >>> exitSpim (-1) :: IO ()
-- *** Exception: ExitFailure 255
exitSpim :: Int -> IO a
exitSpim code = do
  hFlush stdout
  let low :: Int
      low = code `mod` 256
  exitWith (if low == 0 then ExitSuccess else ExitFailure low)

-- | One byte from standard input, or Nothing at end of file (C: @read(0,
-- &c, 1)@).
readByte :: IO (Maybe Word8)
readByte = alloca $ \p -> do
  n :: CInt <- c_read 0 p 1
  if n <= 0 then pure Nothing else Just <$> peek p
