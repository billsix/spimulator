-- | The grammar of SpimC, in Parsec.  There is no separate lexer: each token's parser
-- also skips the blanks, comments and preprocessor lines after it.
module Parser (parseProgram) where

import Control.Monad (guard, void, when)
import Data.Char (chr, digitToInt, isAsciiLower, isAsciiUpper, isDigit, isSpace, ord)
import Data.Functor (($>))
import Data.Functor.Identity (Identity)
import Data.Int (Int32, Int8)
import Data.List (dropWhileEnd, isSuffixOf)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (catMaybes, fromMaybe, mapMaybe)
import Syntax
import Text.Parsec hiding (Empty, token)
import Text.Parsec.Error (errorMessages, showErrorMessages)
import Text.Parsec.Expr (Assoc (AssocLeft), Operator (Infix), buildExpressionParser)

-- | The text each @#define@d name stands for, from its @#define@ on.
type Definitions = Map String String

type Parser = Parsec String Definitions

-- | The program, or the line and the text of the first error.
--
-- >>> parseProgram "int f(int x) { return x[1]; }"
-- Right [Function 1 (Declaration {declaredName = "f", declaredType = Signed 4}) [Declaration {declaredName = "x", declaredType = Signed 4}] (Just (Body [] [Statement {line = 1, action = Return (Just (Dereference (Binary Add (Name "x") (Number 1))))}]))]
-- >>> parseProgram "void f(void) {\n  int x, y;\n}"
-- Left (2,"expecting \"[\", \"=\" or \";\"")
parseProgram :: String -> Either (Int, String) [Item]
parseProgram = either (Left . problem) Right . runParser (blanks *> many item <* eof) headerConstants ""
  where
    problem :: ParseError -> (Int, String)
    problem e = (sourceLine (errorPos e), oneLine (errorMessages' e))
    errorMessages' :: ParseError -> String
    errorMessages' = showErrorMessages "or" "syntax error" "expecting" "unexpected" "end of the file" . errorMessages
    oneLine :: String -> String
    oneLine = foldr1 (\a b -> a ++ "; " ++ b) . filter (not . null) . lines

-- | The constants whose @#define@ is in a header, which spimcc does not read.  The
-- @OS_O_@ flags are Linux's: spimulator hands them to it.
headerConstants :: Definitions
headerConstants =
  Map.fromList
    [ ("true", "1"),
      ("false", "0"),
      ("NULL", "0"),
      ("STDIN", "0"),
      ("STDOUT", "1"),
      ("STDERR", "2"),
      ("OS_O_RDONLY", "0"),
      ("OS_O_WRONLY", "1"),
      ("OS_O_CREAT", "64"),
      ("OS_O_TRUNC", "512")
    ]

-- * Blanks, comments and preprocessor lines

blanks :: Parser ()
blanks = skipMany (void space <|> comment <|> directive)

comment :: Parser ()
comment =
  void (try (string "//") *> skipMany (noneOf "\n"))
    <|> void (try (string "/*") *> manyTill anyChar (void (try (string "*/")) <|> eof))

-- | A preprocessor line.  Only @#define NAME TEXT@ means anything; it fits on a line.
directive :: Parser ()
directive = do
  keyword' :: String <- char '#' *> many (satisfy isAsciiLower)
  when (keyword' == "define") $ do
    defined :: String <- skipMany (char ' ') *> many wordCharacter
    text :: String <- lookAhead (many (noneOf "\n"))
    when ("\\" `isSuffixOf` dropWhileEnd isSpace text) (fail "a #define must fit on one line")
    modifyState (Map.insert defined text)
  skipMany (comment <|> void (noneOf "\n"))

-- * Tokens

lexeme :: Parser a -> Parser a
lexeme p = p <* blanks

wordCharacter :: Parser Char
wordCharacter = satisfy (\c -> isAsciiLower c || isAsciiUpper c || isDigit c || c == '_')

word :: Parser String
word = lexeme ((:) <$> (notFollowedBy (satisfy isDigit) *> wordCharacter) <*> many wordCharacter)

keyword :: String -> Parser ()
keyword text = try (word >>= guard . (== text)) <?> text

typeWords :: [String]
typeWords = ["int", "char", "unsigned", "long", "void", "const", "signed"] ++ Map.keys sizedTypes

-- | The types of @<stdint.h>@ and @<stddef.h>@.
sizedTypes :: Map String Type
sizedTypes =
  Map.fromList
    [ ("int8_t", Signed 1),
      ("int16_t", Signed 2),
      ("int32_t", Signed 4),
      ("uint8_t", Unsigned 1),
      ("uint16_t", Unsigned 2),
      ("uint32_t", Unsigned 4),
      ("size_t", Unsigned 4)
    ]

-- | A name the program chose: any word that C does not keep for itself.
name :: Parser String
name = try (word >>= \w -> guard (w `notElem` reserved) $> w) <?> "a name"
  where
    reserved :: [String]
    reserved =
      typeWords
        ++ words "if else while do for return break continue static sizeof"
        ++ words "switch case default goto struct union enum typedef float double short"

-- | One punctuator: the longest that matches, as in C, so @a--b@ is not @a - -b@.
symbol :: String -> Parser ()
symbol text = lexeme (try (choice (map (try . string) punctuators) >>= guard . (== text))) <?> show text
  where
    punctuators :: [String]
    punctuators =
      words "<<= >>= && || == != <= >= << >> ++ -- += -= *= /= %= &= |= ^= ->"
        ++ words "+ - * / % = < > ! ~ & | ^ ( ) [ ] { } ; , ? : ."

parens :: Parser a -> Parser a
parens = between (symbol "(") (symbol ")")

-- | A decimal, hexadecimal or octal number, or a character.
number :: Parser Int32
number = lexeme (integer <|> fromIntegral . signedByte <$> between (char '\'') (char '\'') (character '\'')) <?> "a number"
  where
    integer :: Parser Int32
    integer = (hexadecimal <|> octal <|> digits 10 <$> many1 (satisfy isDigit)) <* skipMany (oneOf "uUlL") <* notFollowedBy wordCharacter
    hexadecimal :: Parser Int32
    hexadecimal = try (char '0' *> oneOf "xX") *> (digits 16 <$> many1 hexDigit)
    octal :: Parser Int32
    octal = try (char '0' *> (digits 8 <$> many1 octDigit))
    -- a char is signed
    signedByte :: Char -> Int8
    signedByte = fromIntegral . ord

-- | The digits' value, wrapped to 32 bits.
digits :: Int32 -> String -> Int32
digits base = foldl' (\total d -> total * base + fromIntegral (digitToInt d)) 0

-- | One character of a literal that ends at the given quote.
character :: Char -> Parser Char
character quote = (char '\\' *> escape) <|> noneOf [quote, '\\', '\n']
  where
    escape :: Parser Char
    escape =
      choice [char letter' $> meaning | (letter', meaning) <- zip "abfnrtv\\'\"" "\a\b\f\n\r\t\v\\'\""]
        <|> (chr . (`mod` 256) . fromIntegral . digits 8 <$> many1 octDigit)

-- | A string literal; adjacent ones are one string.
text' :: Parser String
text' = concat <$> many1 (lexeme (between (char '"') (char '"') (many (character '"')))) <?> "a string"

-- * Types

-- | A base type and the stars after it.  @const@ changes nothing.
typeName :: Parser Type
typeName = do
  parts :: [String] <- many1 (choice [keyword w $> w | w <- typeWords])
  stars :: [Maybe ()] <- many (Just <$> symbol "*" <|> Nothing <$ keyword "const")
  pure (foldr (const Pointer) (base parts) (catMaybes stars))
  where
    base :: [String] -> Type
    base parts
      | sized : _ <- mapMaybe (`Map.lookup` sizedTypes) parts = sized
      | "void" `elem` parts = Void
      | "char" `elem` parts = if unsigned then Unsigned 1 else Char
      | otherwise = if unsigned then Unsigned 4 else Signed 4
      where
        unsigned :: Bool
        unsigned = "unsigned" `elem` parts

-- * Expressions

expression :: Parser Expression
expression =
  buildExpressionParser
    [ [binary "*" Multiply, binary "/" Divide, binary "%" Remainder],
      [binary "+" Add, binary "-" Subtract],
      [binary "<<" ShiftLeft, binary ">>" ShiftRight],
      [binary "<=" LessOrEqual, binary ">=" GreaterOrEqual, binary "<" Less, binary ">" Greater],
      [binary "==" Equal, binary "!=" NotEqual],
      [binary "&" BitAnd],
      [binary "^" BitXor],
      [binary "|" BitOr],
      [infixLeft "&&" And],
      [infixLeft "||" Or]
    ]
    unary
  where
    binary :: String -> BinaryOperator -> Operator String Definitions Identity Expression
    binary text = infixLeft text . Binary
    infixLeft :: String -> (Expression -> Expression -> Expression) -> Operator String Definitions Identity Expression
    infixLeft text build = Infix (build <$ symbol text) AssocLeft

unary :: Parser Expression
unary =
  choice
    [ Unary Negate <$ symbol "-" <*> unary,
      Unary Not <$ symbol "!" <*> unary,
      Unary Complement <$ symbol "~" <*> unary,
      Dereference <$ symbol "*" <*> unary,
      AddressOf <$ symbol "&" <*> unary,
      keyword "sizeof" *> (parens (SizeOfType <$> typeName <|> sizeOfName) <|> sizeOfName),
      try (Cast <$> parens typeName) <*> unary,
      foldl' (\array index -> Dereference (Binary Add array index)) <$> primary <*> many subscript
    ]
  where
    sizeOfName :: Parser Expression
    sizeOfName = name >>= \n -> option (SizeOfName n) (SizeOfElement n <$ between (symbol "[") (symbol "]") number)
    subscript :: Parser Expression
    subscript = between (symbol "[") (symbol "]") expression

primary :: Parser Expression
primary = Number <$> number <|> Text <$> text' <|> parens expression <|> (name >>= named) <?> "an expression"
  where
    named :: String -> Parser Expression
    named n = call n <|> (getState >>= maybe (pure (Name n)) (fmap (Defined n) . replacement n) . Map.lookup n)
    call :: String -> Parser Expression
    call callee = do
      arguments :: [Expression] <- parens (expression `sepBy` symbol ",")
      when (length arguments > 4) (fail "more than four arguments")
      pure (Call callee arguments)

-- | Parse a definition's text where its name is used, as an expression of its own.
-- As in C, the name means nothing special inside its own definition.
replacement :: String -> String -> Parser Expression
replacement defined text = do
  definitions :: Definitions <- getState
  either
    (const (fail ("the #define of " ++ defined ++ " is not one expression")))
    pure
    (runParser (blanks *> expression <* eof) (Map.delete defined definitions) "" text)

-- * Statements

currentLine :: Parser Int
currentLine = sourceLine <$> getPosition

block :: Parser [Statement]
block = symbol "{" *> manyTill statement (symbol "}")

statement :: Parser Statement
statement =
  Statement
    <$> currentLine
    <*> choice
      [ Block <$> block,
        Block [] <$ symbol ";",
        If <$ keyword "if" <*> parens expression <*> statement <*> optionMaybe (keyword "else" *> statement),
        While <$ keyword "while" <*> parens expression <*> statement,
        DoWhile <$ keyword "do" <*> statement <* keyword "while" <*> parens expression <* symbol ";",
        keyword "for" *> (parens forParts <*> statement),
        Break <$ keyword "break" <* symbol ";",
        Continue <$ keyword "continue" <* symbol ";",
        Return <$ keyword "return" <*> optionMaybe expression <* symbol ";",
        (typeName $> () <|> keyword "static")
          *> fail "declarations go at the top of the function, before any statement",
        simple <* symbol ";"
      ]
  where
    forParts :: Parser (Statement -> Action)
    forParts = For <$> part <* symbol ";" <*> optionMaybe expression <* symbol ";" <*> part
    part :: Parser (Maybe Statement)
    part = optionMaybe (Statement <$> currentLine <*> simple)

-- | A statement that a @for@ can also start or step with.
simple :: Parser Action
simple = (step <*> unary) <|> (unary >>= rest)
  where
    -- ++ and -- are statements only, before or after their variable
    step :: Parser (Expression -> Action)
    step = choice [(\target -> Update operator target (Number 1)) <$ symbol text | (text, operator) <- [("++", Add), ("--", Subtract)]]
    rest :: Expression -> Parser Action
    rest target =
      choice
        ( (Assign target <$ symbol "=" <*> expression)
            : (step <*> pure target)
            : [Update operator target <$ symbol (text ++ "=") <*> expression | (text, operator) <- compound]
        )
        <|> pure (Evaluate target)
    compound :: [(String, BinaryOperator)]
    compound =
      [ ("+", Add),
        ("-", Subtract),
        ("*", Multiply),
        ("/", Divide),
        ("%", Remainder),
        ("&", BitAnd),
        ("|", BitOr),
        ("^", BitXor),
        ("<<", ShiftLeft),
        (">>", ShiftRight)
      ]

-- * Declarations

-- | A declaration at file scope.
item :: Parser Item
item = do
  start :: Int <- currentLine
  optional (keyword "__attribute__" *> parens (parens (keyword "noreturn")))
  optional (keyword "static")
  declared :: Declaration <- flip Declaration <$> typeName <*> name
  function start declared <|> variable start declared

function :: Int -> Declaration -> Parser Item
function start declared = do
  parameters :: [Declaration] <- parens (none <|> parameter `sepBy` symbol ",")
  when (length parameters > 4) (fail "more than four parameters")
  Function start declared parameters <$> (Nothing <$ symbol ";" <|> Just <$> body)
  where
    none :: Parser [Declaration]
    none = try (keyword "void" *> lookAhead (symbol ")")) $> []
    parameter :: Parser Declaration
    parameter = flip Declaration <$> typeName <*> name

-- | A function's body: every declaration comes before the first statement.
body :: Parser Body
body = do
  locals :: [(Declaration, Maybe Statement)] <- symbol "{" *> many local'
  statements :: [Statement] <- manyTill statement (symbol "}")
  pure (Body (map fst locals) (mapMaybe snd locals ++ statements))
  where
    local' :: Parser (Declaration, Maybe Statement)
    local' = do
      start :: Int <- currentLine
      t :: Type <- typeName
      n :: String <- name
      size :: Maybe Int <- optionMaybe (between (symbol "[") (symbol "]") arrayLength)
      first :: Maybe Expression <- optionMaybe (symbol "=" *> expression) <* symbol ";"
      pure (Declaration n (maybe t (`Array` t) size), Statement start . Assign (Name n) <$> first)

-- | An array's length: a number, or a name @#define@d as one.
arrayLength :: Parser Int
arrayLength = fromIntegral <$> (number <|> (name >>= definedNumber >>= maybe (fail "an array length must be a number or a #define") pure))

-- | The number a name is @#define@d as, if it is.
definedNumber :: String -> Parser (Maybe Int32)
definedNumber n = do
  definitions :: Definitions <- getState
  pure (Map.lookup n definitions >>= either (const Nothing) Just . runParser (blanks *> number <* eof) Map.empty "")

-- | The rest of a file-scope variable, after its type and name.  An array written @[]@
-- takes its length from its initializer.
variable :: Int -> Declaration -> Parser Item
variable start (Declaration n t) = do
  size :: Maybe (Maybe Int) <- optionMaybe (between (symbol "[") (symbol "]") (optionMaybe arrayLength))
  first :: Initializer <- option Zero (symbol "=" *> initializer size)
  -- the length of an array written []
  given :: Int <- case (size, first) of
    (Just Nothing, Zero) -> fail "an array written [] needs an initializer"
    (_, Characters text) -> pure (length text + 1)
    (_, Constants values) -> pure (length values)
    (_, _) -> pure 1
  symbol ";"
  pure (Variable start (Declaration n (maybe t ((`Array` t) . fromMaybe given) size)) first)
  where
    initializer :: Maybe (Maybe Int) -> Parser Initializer
    initializer size =
      (maybe PointerTo (const Characters) size <$> text')
        <|> (Constants <$> between (symbol "{") (symbol "}") (constant `sepEndBy1` symbol ","))
        <|> (Constants . pure <$> constant)
    -- a cast in front changes nothing: the variable's own type decides
    constant :: Parser Constant
    constant = optional (parens typeName) *> ((Literal . negate <$ symbol "-" <*> value) <|> (Literal <$> number) <|> (name >>= address))
    value :: Parser Int32
    value = number <|> (name >>= definedNumber >>= maybe (fail "expected a number") pure)
    address :: String -> Parser Constant
    address used = maybe (AddressOfName used) Literal <$> definedNumber used
