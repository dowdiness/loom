///|
#derive(Debug, Eq)
pub(all) enum SyntaxKind {
  LambdaToken
  DotToken
  LeftParenToken
  RightParenToken
  PlusToken
  MinusToken
  IfKeyword
  ThenKeyword
  ElseKeyword
  FnKeyword
  LetKeyword
  EqToken
  LBraceToken
  RBraceToken
  CommaToken
  SemicolonToken
  ColonToken
  ArrowToken
  FatArrowToken
  HoleToken
  IdentToken
  IntToken
  WhitespaceToken
  NewlineToken
  ErrorToken
  EofToken
  LambdaExpr
  AppExpr
  BinaryExpr
  IfExpr
  ParenExpr
  IntLiteral
  VarRef
  ErrorNode
  SourceFile
  LetDef
  ParamList
  BlockExpr
  HoleLiteral
  TypeAnnot
  TypeInt
  TypeUnit
  TypeArrow
  IfCondition
  IfThen
  IfElse
  LambdaBody
}

///|
pub impl Show for SyntaxKind with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub fn SyntaxKind::is_token(self : SyntaxKind) -> Bool {
  match self {
    LambdaToken
    | DotToken
    | LeftParenToken
    | RightParenToken
    | PlusToken
    | MinusToken
    | IfKeyword
    | ThenKeyword
    | ElseKeyword
    | FnKeyword
    | LetKeyword
    | EqToken
    | LBraceToken
    | RBraceToken
    | CommaToken
    | SemicolonToken
    | ColonToken
    | ArrowToken
    | FatArrowToken
    | HoleToken
    | IdentToken
    | IntToken
    | WhitespaceToken
    | NewlineToken
    | ErrorToken
    | EofToken => true
    _ => false
  }
}

///|
pub impl @seam.ToRawKind for SyntaxKind with fn to_raw(self) {
  let n : Int32 = match self {
    LambdaToken => 0
    DotToken => 1
    LeftParenToken => 2
    RightParenToken => 3
    PlusToken => 4
    MinusToken => 5
    IfKeyword => 6
    ThenKeyword => 7
    ElseKeyword => 8
    FnKeyword => 43
    LetKeyword => 23
    EqToken => 25
    LBraceToken => 29
    RBraceToken => 30
    CommaToken => 31
    SemicolonToken => 32
    ColonToken => 37
    ArrowToken => 38
    FatArrowToken => 44
    HoleToken => 35
    IdentToken => 9
    IntToken => 10
    WhitespaceToken => 11
    NewlineToken => 28
    ErrorToken => 12
    EofToken => 13
    LambdaExpr => 14
    AppExpr => 15
    BinaryExpr => 16
    IfExpr => 17
    ParenExpr => 18
    IntLiteral => 19
    VarRef => 20
    ErrorNode => 21
    SourceFile => 22
    LetDef => 27
    ParamList => 33
    BlockExpr => 34
    HoleLiteral => 36
    TypeAnnot => 39
    TypeInt => 40
    TypeUnit => 41
    TypeArrow => 42
    IfCondition => 45
    IfThen => 46
    IfElse => 47
    LambdaBody => 48
  }
  @seam.RawKind(n)
}

///|
pub impl @seam.FromRawKind for SyntaxKind with fn from_raw(raw) {
  let @seam.RawKind(n) = raw
  match n {
    0 => LambdaToken
    1 => DotToken
    2 => LeftParenToken
    3 => RightParenToken
    4 => PlusToken
    5 => MinusToken
    6 => IfKeyword
    7 => ThenKeyword
    8 => ElseKeyword
    43 => FnKeyword
    23 => LetKeyword
    25 => EqToken
    29 => LBraceToken
    30 => RBraceToken
    31 => CommaToken
    32 => SemicolonToken
    37 => ColonToken
    38 => ArrowToken
    44 => FatArrowToken
    35 => HoleToken
    9 => IdentToken
    10 => IntToken
    11 => WhitespaceToken
    28 => NewlineToken
    12 => ErrorToken
    13 => EofToken
    14 => LambdaExpr
    15 => AppExpr
    16 => BinaryExpr
    17 => IfExpr
    18 => ParenExpr
    19 => IntLiteral
    20 => VarRef
    21 => ErrorNode
    22 => SourceFile
    27 => LetDef
    33 => ParamList
    34 => BlockExpr
    36 => HoleLiteral
    39 => TypeAnnot
    40 => TypeInt
    41 => TypeUnit
    42 => TypeArrow
    45 => IfCondition
    46 => IfThen
    47 => IfElse
    48 => LambdaBody
    _ => abort("unknown raw kind: " + n.to_string())
  }
}

///|
pub impl @seam.IsTrivia for SyntaxKind with fn is_trivia(self) {
  self == WhitespaceToken
}

///|
pub impl @seam.IsError for SyntaxKind with fn is_error(self) {
  self == ErrorNode || self == ErrorToken
}

///|
pub impl @loom.SyntaxKinds for SyntaxKind with fn root() {
  SourceFile
}

///|
pub impl @loom.SyntaxKinds for SyntaxKind with fn error() {
  ErrorNode
}

///|
pub impl @loom.SyntaxKinds for SyntaxKind with fn trivia_kinds() {
  [WhitespaceToken]
}

///|
pub extend SyntaxKind with @dowdiness/seam.FromRawKind::{from_raw}

///|
pub extend SyntaxKind with @dowdiness/seam.IsError::{is_error}

///|
pub extend SyntaxKind with @dowdiness/seam.IsTrivia::{is_trivia}

///|
pub extend SyntaxKind with @dowdiness/seam.ToRawKind::{to_raw}

///|
pub extend SyntaxKind with Show::{output, to_string}
