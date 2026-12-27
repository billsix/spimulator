{-# LANGUAGE RecordWildCards #-}

-- | The symbol table (C: src/symbol-table.c, and @eval_imm_expr@ from
-- src/instruction.c).
--
-- Labels live in a hash table of 8191 buckets, using the C engine's hash
-- function, because @print_symbols@ and the undefined-symbol report list
-- labels in bucket order.  A label used before it is defined collects
-- "uses"; when the label is defined, each use is patched.
module SymbolTable
  ( initializeSymbolTable,
    labelIsDefined,
    lookupLabel,
    recordLabel,
    recordConstant,
    makeLabelGlobal,
    recordInstructionUsesSymbol,
    recordDataUsesSymbol,
    resolveLabelUses,
    resolveALabel,
    flushLocalLabels,
    findSymbolAddress,
    printSymbols,
    undefinedSymbolString,
    allLabels,
    evaluateImmediateExpression,
    symbolIsDefined,
  )
where

import AsmCommon
import Control.Monad (forM, forM_, unless, when)
import Data.Array.IO (readArray, writeArray)
import Data.Bits (complement, shiftR, (.&.))
import Data.Char (ord)
import Data.IORef (IORef, newIORef)
import Data.Int (Int32)
import Data.Word (Word32)
import InstFormat (printInstruction)
import Instruction
import Memory
import Opcodes
import Output (cError, writeError)
import State
import Text.Printf (printf)
import Types

-- $setup
-- >>> import Numeric (showHex)
-- >>> machine :: Spim <- newSpim
-- >>> makeMemory machine
-- >>> :{
-- let immediate :: Int32 -> Maybe Label -> ImmediateExpression
--     immediate offset symbol = ImmediateExpression {immediateExpressionOffset = offset, immediateExpressionSymbol = symbol, immediateExpressionBits = 0, immediateExpressionProgramCounterRelative = False}
-- :}

-- | The number of hash buckets (C: @LABEL_HASH_TABLE_SIZE@).
--
-- >>> tableSize
-- 8191
tableSize :: Int
tableSize = 8191

-- | The bucket for a name (C: @get_hash@).  Characters are C's signed
-- @char@, so a byte of 128 or more counts as negative.
--
-- >>> map hashOf ["", "a"]
-- [0,710]
hashOf :: String -> Int
hashOf name = fromIntegral ((h .&. (2 ^ (30 :: Int) - 1)) `rem` fromIntegral tableSize)
  where
    h :: Word32
    h = foldl step (fromIntegral (length name)) name :: Word32
    step :: (Num a) => a -> Char -> a
    step acc c = acc * 613 + signedChar c
    signedChar :: (Num b) => Char -> b
    signedChar c =
      let b :: Int
          b = ord c
       in if b >= 128 then fromIntegral (b - 256 :: Int) else fromIntegral b

-- | Empty the table (C: @initialize_symbol_table@).
--
-- >>> label :: Label <- lookupLabel machine "loop"
-- >>> initializeSymbolTable machine
-- >>> fmap labelName <$> labelIsDefined machine "loop"
-- Nothing
initializeSymbolTable :: Spim -> IO ()
initializeSymbolTable s = do
  forM_ [0 .. tableSize - 1] $ \i -> writeArray (labelTable s) i []
  set (localLabels s) []

-- | The label with this name, if it is in the table (C: @label_is_defined@,
-- which despite its name does not check that the label has an address).
--
-- >>> fmap labelName <$> labelIsDefined machine "loop"
-- Nothing
-- >>> label :: Label <- lookupLabel machine "loop"
-- >>> fmap labelName <$> labelIsDefined machine "loop"
-- Just "loop"
labelIsDefined :: Spim -> String -> IO (Maybe Label)
labelIsDefined s name = do
  bucket :: [Label] <- readArray (labelTable s) (hashOf name)
  pure
    ( case filter ((== name) . labelName) bucket of
        (l : _) -> Just l
        [] -> Nothing
    )

-- | The label with this name, created (undefined) if it is new
-- (C: @lookup_label@).
--
-- >>> label :: Label <- lookupLabel machine "loop"
-- >>> (labelName label, labelIdentifier label)
-- ("loop",0)
-- >>> get (labelAddress label)
-- 0
-- >>> again :: Label <- lookupLabel machine "loop"
-- >>> again == label
-- True
lookupLabel :: Spim -> String -> IO Label
lookupLabel s name = do
  found :: Maybe Label <- labelIsDefined s name
  case found of
    Just l -> pure l
    Nothing -> do
      n :: Int <- get (labelCounter s)
      set (labelCounter s) (n + 1)
      l :: Label <- do
        labelAddress :: IORef Word32 <- newIORef 0
        labelGlobal :: IORef Bool <- newIORef False
        labelGlobalPointer :: IORef Bool <- newIORef False
        labelConstant :: IORef Bool <- newIORef False
        labelUses :: IORef [LabelUse] <- newIORef []
        pure Label {labelIdentifier = n, labelName = name, ..}
      let h :: Int
          h = hashOf name
      bucket :: [Label] <- readArray (labelTable s) h
      writeArray (labelTable s) h (l : bucket)
      pure l

-- | Does the symbol have its value (C: @SYMBOL_IS_DEFINED@)?  A label is
-- defined once it has an address, and no address is 0.  A constant is
-- defined whatever its value: @ZERO = 0@ defines @ZERO@.
--
-- >>> label :: Label <- lookupLabel machine "loop"
-- >>> symbolIsDefined label
-- False
-- >>> set (labelAddress label) 0x00400000
-- >>> symbolIsDefined label
-- True
-- >>> zero :: Label <- recordConstant machine "ZERO" 0
-- >>> symbolIsDefined zero
-- True
symbolIsDefined :: Label -> IO Bool
symbolIsDefined l = do
  address :: Word32 <- get (labelAddress l)
  isConstant :: Bool <- get (labelConstant l)
  pure (address /= 0 || isConstant)

-- | Define a label at an address (C: @record_label@).
--
-- The last argument says whether to patch the uses recorded so far.
--
-- >>> label :: Label <- recordLabel machine "main" 0x00400000 True
-- >>> (`showHex` "") <$> get (labelAddress label)
-- "400000"
-- >>> again :: Label <- recordLabel machine "main" 0x00400004 True
-- spim: (parser) Label is defined for the second time on line 1 of file (input)
-- <BLANKLINE>
-- >>> (`showHex` "") <$> get (labelAddress again)
-- "400000"
recordLabel :: Spim -> String -> Word32 -> Bool -> IO Label
recordLabel s name effectiveAddress resolve = do
  l :: Label <- lookupLabel s name
  gp :: Bool <- get (labelGlobalPointer l)
  defined :: Bool <- symbolIsDefined l
  if not gp && defined
    then parseError s "Label is defined for the second time" >> pure l
    else do
      unless gp $ set (labelAddress l) effectiveAddress
      finishDefinition s l effectiveAddress resolve

-- | Define a name as a constant (@NAME = VALUE@; C: @record_constant@) and
-- patch the uses recorded so far.  The value may be 0.
--
-- >>> zero :: Label <- recordConstant machine "ZERO" 0
-- >>> (,) <$> get (labelAddress zero) <*> get (labelConstant zero)
-- (0,True)
-- >>> again :: Label <- recordConstant machine "ZERO" 4
-- spim: (parser) Label is defined for the second time on line 1 of file (input)
-- <BLANKLINE>
-- >>> get (labelAddress again)
-- 0
recordConstant :: Spim -> String -> Word32 -> IO Label
recordConstant s name value = do
  l :: Label <- lookupLabel s name
  gp :: Bool <- get (labelGlobalPointer l)
  defined :: Bool <- symbolIsDefined l
  if not gp && defined
    then parseError s "Label is defined for the second time" >> pure l
    else do
      unless gp $ set (labelAddress l) value
      -- Before the uses are resolved: resolving asks whether the symbol is
      -- defined, and for a constant equal to 0 only this flag says so.
      set (labelConstant l) True
      finishDefinition s l value True

-- | What follows giving a label its value (C: @finish_definition@): tell
-- the listeners, patch the forward uses if asked, and put a label that is
-- not global among the file's local labels.
finishDefinition :: Spim -> Label -> Word32 -> Bool -> IO Label
finishDefinition s l effectiveAddress resolve = do
  global :: Bool <- get (labelGlobal l)
  fire s (EventLabelDefinition effectiveAddress (labelName l) global)
  when resolve $ resolveLabelUses s l
  unless global $ modify (localLabels s) (l :)
  pure l

-- | C: @make_label_global@.
--
-- >>> label :: Label <- makeLabelGlobal machine "main"
-- >>> get (labelGlobal label)
-- True
makeLabelGlobal :: Spim -> String -> IO Label
makeLabelGlobal s name = do
  l :: Label <- lookupLabel s name
  set (labelGlobal l) True
  pure l

-- | Remember that an instruction uses a label not yet defined
-- (C: @record_inst_uses_symbol@).  An instruction assembled into the data
-- segment is copied, since the original is stored as a word and dropped.
--
-- >>> label :: Label <- lookupLabel machine "later"
-- >>> instruction :: InstructionRef <- newIORef (emptyInstruction 0)
-- >>> recordInstructionUsesSymbol machine instruction label
-- >>> length <$> get (labelUses label)
-- 1
recordInstructionUsesSymbol :: Spim -> InstructionRef -> Label -> IO ()
recordInstructionUsesSymbol s instruction l = do
  inData :: Bool <- get (dataDirective s)
  (ref, at) :: (InstructionRef, Word32) <-
    if inData
      then do
        copy :: InstructionRef <- get instruction >>= newIORef
        (,) copy <$> currentDataLocation s
      else (,) instruction <$> currentTextLocation s
  modify (labelUses l) (UseInstruction ref at :)
  fire s (EventForwardReference at (labelName l))

-- | Remember that a datum uses a label not yet defined
-- (C: @record_data_uses_symbol@).
--
-- The arguments after the label are the constant added to its address and
-- the datum's width in bytes.
--
-- >>> label :: Label <- lookupLabel machine "later"
-- >>> recordDataUsesSymbol machine dataBottom label 4 4
-- >>> defined :: Label <- recordLabel machine "later" 0x10000020 True
-- >>> (`showHex` "") <$> memoryReadWord machine dataBottom
-- "10000024"
recordDataUsesSymbol :: Spim -> Word32 -> Label -> Int32 -> Int -> IO ()
recordDataUsesSymbol s at l offset width = do
  modify (labelUses l) (UseData at offset width :)
  fire s (EventForwardReference at (labelName l))

-- | Patch every use of a label that has just been defined
-- (C: @resolve_label_uses@).
--
-- >>> label :: Label <- lookupLabel machine "later"
-- >>> recordDataUsesSymbol machine dataBottom label 0 2
-- >>> set (labelAddress label) 0x10001234
-- >>> resolveLabelUses machine label
-- >>> (`showHex` "") <$> memoryReadWord machine dataBottom
-- "1234"
-- >>> length <$> get (labelUses label)
-- 0
resolveLabelUses :: Spim -> Label -> IO ()
resolveLabelUses s l = do
  uses :: [LabelUse] <- get (labelUses l)
  address :: Word32 <- get (labelAddress l)
  sbot :: Word32 <- get (stackBottom s)
  forM_ uses $ \use -> do
    at :: Word32 <- case use of
      UseData at offset width -> do
        let value :: Int32
            value = fromIntegral address + offset :: Int32
        forM_ [0 .. width - 1] $ \i ->
          memoryWriteByte s (at + fromIntegral i) (fromIntegral ((fromIntegral value :: Word32) `shiftR` (8 * i)) .&. 0xff)
        pure at
      UseInstruction instruction at -> do
        resolveSubtract s l instruction at
        when (at >= dataBottom && at < sbot) $ do
          encoding :: Int32 <- get instruction >>= instructionEncodeIO
          memoryWriteWord s at encoding
        pure at
    fire s (EventForwardResolved at (labelName l) (fromIntegral address))
  set (labelUses l) []

-- | Fill in a label in an instruction assembled at the current location
-- (C: @resolve_a_label@).
--
-- >>> set (nextTextLocation machine) 0x00400000
-- >>> instruction :: InstructionRef <- newIORef (emptyInstruction (opcodeToken TOKEN_ADDI_OPCODE)) {instructionExpression = Just (immediate 5 Nothing)}
-- >>> resolveALabel machine Nothing instruction
-- >>> instructionImmediate <$> get instruction
-- 5
resolveALabel :: Spim -> Maybe Label -> InstructionRef -> IO ()
resolveALabel s l instruction = do
  inData :: Bool <- get (dataDirective s)
  programCounter :: Word32 <- if inData then currentDataLocation s else currentTextLocation s
  resolveSubtractMaybe s l instruction programCounter

-- | 'resolveSubtractMaybe' for an instruction whose label is known.
--
-- >>> label :: Label <- recordLabel machine "target" 0x00400010 False
-- >>> instruction :: InstructionRef <- newIORef (emptyInstruction (opcodeToken TOKEN_J_OPCODE)) {instructionExpression = Just (immediate 0 (Just label))}
-- >>> resolveSubtract machine label instruction 0x00400000
-- >>> (`showHex` "") . instructionTarget <$> get instruction
-- "100004"
resolveSubtract :: Spim -> Label -> InstructionRef -> Word32 -> IO ()
resolveSubtract s l = resolveSubtractMaybe s (Just l)

-- | Compute an instruction's immediate field from its now-known expression
-- (C: @resolve_a_label_sub@): a branch gets a word offset, a jump a 26-bit
-- target, anything else the low 16 bits.
--
-- The label argument is not read: the instruction's own expression names
-- it.  An instruction without an expression is left alone.
--
-- >>> instruction :: InstructionRef <- newIORef (emptyInstruction (opcodeToken TOKEN_ADDI_OPCODE)) {instructionExpression = Just (immediate (-3) Nothing)}
-- >>> resolveSubtractMaybe machine Nothing instruction 0x00400000
-- >>> instructionImmediate <$> get instruction
-- -3
resolveSubtractMaybe :: Spim -> Maybe Label -> InstructionRef -> Word32 -> IO ()
resolveSubtractMaybe s _ instruction programCounter = do
  i0 :: Instruction <- get instruction
  case instructionExpression i0 of
    Nothing -> pure ()
    Just e0 -> resolveExpression s instruction i0 e0 programCounter

-- | Compute the immediate field of an instruction from one expression, the
-- work of 'resolveSubtractMaybe'.  An expression relative to the program
-- counter first gets the instruction's address subtracted.
--
-- >>> label :: Label <- recordLabel machine "target" 0x00400010 False
-- >>> let expression = (immediate 0 (Just label)) {immediateExpressionProgramCounterRelative = True} :: ImmediateExpression
-- >>> let branch = (emptyInstruction (opcodeToken TOKEN_BEQ_OPCODE)) {instructionExpression = Just expression} :: Instruction
-- >>> instruction :: InstructionRef <- newIORef branch
-- >>> resolveExpression machine instruction branch expression 0x00400000
-- >>> instructionImmediate <$> get instruction
-- 4
resolveExpression :: Spim -> InstructionRef -> Instruction -> ImmediateExpression -> Word32 -> IO ()
resolveExpression s instruction i0 e0 programCounter = do
  let e :: ImmediateExpression
      e = if immediateExpressionProgramCounterRelative e0 then e0 {immediateExpressionOffset = fromIntegral (0 - programCounter)} else e0
  set instruction i0 {instructionExpression = Just e}
  defined :: Bool <- maybe (pure True) symbolIsDefined (immediateExpressionSymbol e)
  if not defined
    then cError ("Resolving undefined symbol: " ++ maybe "" labelName (immediateExpressionSymbol e) ++ "\n")
    else do
      let op :: Int
          op = instructionOpcode i0
      (value, fieldMask) :: (Int32, Int32) <-
        if opcodeIsBranch op
          then do
            byteOffset :: Int32 <- evaluateImmediateExpression s e {immediateExpressionBits = 0}
            delayed :: Bool <- get (optionDelayedBranches s)
            let wordOffset :: Int32
                wordOffset = (byteOffset `quot` 4) - (if delayed then 1 else 0)
            when (wordOffset < -32768 || wordOffset > 32767) $
              cError (printf "Branch target is out of range (more than 128 KB away) at pc 0x%x\n" programCounter)
            pure (fromIntegral (fromIntegral wordOffset .&. (0xffff :: Word32)), 0xffff)
          else
            if opcodeIsJump op
              then do
                v :: Int32 <- evaluateImmediateExpression s e
                when ((fromIntegral v .&. 0xf0000000) /= (programCounter .&. 0xf0000000)) $
                  cError (printf "Target of jump differs in high-order 4 bits from instruction pc 0x%x\n" programCounter)
                pure ((v .&. 0x0fffffff) `shiftR` 2, -1)
              else do
                v :: Int32 <- evaluateImmediateExpression s e
                when (opcodeIsLoadStore op && v .&. 0x8000 /= 0) $ compensateLui s e programCounter
                pure (v, 0xffff)
      let high :: Int32
          high = value .&. complement fieldMask
      when (high /= 0 && high /= fromIntegral (0xffff0000 :: Word32)) $ do
        cError "Immediate value is too large for field: "
        printInstruction s programCounter
      i1 :: Instruction <- get instruction
      let i2 :: Instruction
          i2 = if opcodeIsJump op then setTarget (fromIntegral value) i1 else setImmediate value i1
      encoding :: Int32 <- instructionEncodeIO i2
      set instruction i2 {instructionEncoding = encoding}

-- | A load or store sign-extends its 16-bit offset, so when the low half
-- of the address is "negative", the @lui@ that loaded the high half (one
-- or two instructions back) must load one more.
--
-- >>> label :: Label <- recordLabel machine "big" 0x10018000 False
-- >>> let high = (immediate 0 (Just label)) {immediateExpressionBits = 1} :: ImmediateExpression
-- >>> lui :: InstructionRef <- newIORef (emptyInstruction (opcodeToken TOKEN_LUI_OPCODE)) {instructionExpression = Just high}
-- >>> memoryWriteInstruction machine textBottom (Just lui)
-- >>> compensateLui machine high {immediateExpressionBits = -1} (textBottom + 4)
-- >>> fmap immediateExpressionOffset . instructionExpression <$> get lui
-- Just 65536
compensateLui :: Spim -> ImmediateExpression -> Word32 -> IO ()
compensateLui s e programCounter = do
  previous :: Maybe InstructionRef <- memoryReadInstruction s (programCounter - 4)
  previousPrevious :: Maybe InstructionRef <- memoryReadInstruction s (programCounter - 8)
  okPrevious :: Bool <- isPlainLui previous
  if okPrevious
    then bump previous
    else do
      okPreviousPrevious :: Bool <- isPlainLui previousPrevious
      when okPreviousPrevious $ bump previousPrevious
  where
    isPlainLui :: Maybe InstructionRef -> IO Bool
    isPlainLui Nothing = pure False
    isPlainLui (Just ref) = do
      i :: Instruction <- get ref
      pure $ case instructionExpression i of
        Just pe -> isToken TOKEN_LUI_OPCODE (instructionOpcode i) && immediateExpressionSymbol e == immediateExpressionSymbol pe && instructionImmediate i == 0
        Nothing -> False
    bump :: Maybe InstructionRef -> IO ()
    bump Nothing = pure ()
    bump (Just ref) = modify ref (\i -> i {instructionExpression = fmap (\pe -> pe {immediateExpressionOffset = immediateExpressionOffset pe + 0x10000}) (instructionExpression i)})

-- | The value of an immediate expression (C: @eval_imm_expr@).
--
-- 'immediateExpressionBits' picks the high or the low half of the value.
--
-- >>> evaluateImmediateExpression machine (immediate 7 Nothing)
-- 7
-- >>> (`showHex` "") <$> evaluateImmediateExpression machine (immediate 0x12345678 Nothing) {immediateExpressionBits = 1}
-- "1234"
-- >>> (`showHex` "") <$> evaluateImmediateExpression machine (immediate 0x12345678 Nothing) {immediateExpressionBits = -1}
-- "5678"
-- >>> label :: Label <- lookupLabel machine "nowhere"
-- >>> evaluateImmediateExpression machine (immediate 4 (Just label))
-- Evaluated undefined symbol: nowhere
-- 0
evaluateImmediateExpression :: Spim -> ImmediateExpression -> IO Int32
evaluateImmediateExpression _ e = do
  value :: Int32 <- case immediateExpressionSymbol e of
    Nothing -> pure (immediateExpressionOffset e)
    Just l -> do
      address :: Word32 <- get (labelAddress l)
      defined :: Bool <- symbolIsDefined l
      if defined
        then pure (immediateExpressionOffset e + fromIntegral address)
        else do
          cError ("Evaluated undefined symbol: " ++ labelName l ++ "\n")
          pure 0
  pure $
    if immediateExpressionBits e > 0
      then (value `shiftR` 16) .&. 0xffff
      else if immediateExpressionBits e < 0 then value .&. 0xffff else value

-- | At the end of a file, drop its non-global labels from the table so
-- the next file cannot see them (C: @flush_local_labels@).
--
-- >>> global :: Label <- makeLabelGlobal machine "main"
-- >>> mapM_ (\name -> recordLabel machine name 0x00400000 False) ["main", "loop"]
-- >>> flushLocalLabels machine True
-- >>> map labelName <$> allLabels machine
-- ["main"]
flushLocalLabels :: Spim -> Bool -> IO ()
flushLocalLabels s warn = do
  locals :: [Label] <- get (localLabels s)
  forM_ locals $ \l -> do
    let h :: Int
        h = hashOf (labelName l)
    bucket :: [Label] <- readArray (labelTable s) h
    case break ((== labelName l) . labelName) bucket of
      (before, entry : after) -> do
        writeArray (labelTable s) h (before ++ after)
        defined :: Bool <- symbolIsDefined entry
        when (warn && not defined) $
          cError ("Warning: local symbol " ++ labelName entry ++ " was not defined\n")
      _ -> pure ()
  set (localLabels s) []

-- | A label's address, or 0 (C: @find_symbol_address@; it creates the
-- label if it is new).
--
-- >>> findSymbolAddress machine "nowhere"
-- 0
-- >>> label :: Label <- recordLabel machine "main" 0x00400000 False
-- >>> (`showHex` "") <$> findSymbolAddress machine "main"
-- "400000"
findSymbolAddress :: Spim -> String -> IO Word32
findSymbolAddress s name = lookupLabel s name >>= get . labelAddress

-- | Every label, in bucket order.
--
-- >>> label :: Label <- lookupLabel machine "a"
-- >>> map labelName <$> allLabels machine
-- ["a"]
allLabels :: Spim -> IO [Label]
allLabels s = concat <$> forM [0 .. tableSize - 1] (readArray (labelTable s))

-- | C: @print_symbols@.
--
-- >>> global :: Label <- makeLabelGlobal machine "main"
-- >>> defined :: Label <- recordLabel machine "main" 0x00400000 False
-- >>> printSymbols machine
-- g	main at 0x00400000
printSymbols :: Spim -> IO ()
printSymbols s = do
  ls :: [Label] <- allLabels s
  forM_ ls $ \l -> do
    g :: Bool <- get (labelGlobal l)
    a :: Word32 <- get (labelAddress l)
    writeError (printf "%s%s at 0x%08x\n" (if g then "g\t" else "\t" :: String) (labelName l) a)

-- | The names of the undefined labels, one per line, or Nothing
-- (C: @undefined_symbol_string@).
--
-- >>> undefinedSymbolString machine
-- Nothing
-- >>> label :: Label <- lookupLabel machine "missing"
-- >>> undefinedSymbolString machine
-- Just "missing\n"
undefinedSymbolString :: Spim -> IO (Maybe String)
undefinedSymbolString s = do
  ls :: [Label] <- allLabels s
  names :: [String] <- concat <$> forM ls (\l -> do defined :: Bool <- symbolIsDefined l; pure [labelName l | not defined])
  pure (if null names then Nothing else Just (concatMap (++ "\n") names))
