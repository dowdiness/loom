///|
test "extract_raw_pairs handles bare integers, RawKind wrappers, and formatting variations" {
  let src =
    #|///|
    #|pub impl @seam.ToRawKind for SyntaxKind with fn to_raw(self) {
    #|  // Comment inside body: FakeComment => 999
    #|  let n : Int32 = match self {
    #|    // Leading comment: GhostToken => 100
    #|    AlphaToken => 0,
    #|    SyntaxKind::BetaToken =>
    #|      // Intervening comment
    #|      @seam.RawKind(1),
    #|    GammaToken => RawKind(2) // Trailing comment: Ignored => 888
    #|    DeltaToken => (3 : Int32)
    #|  }
    #|  @seam.RawKind(n)
    #|}
  let pairs = extract_raw_pairs(src)
  debug_inspect(
    pairs,
    content=(
      #|[
      #|  ("AlphaToken", 0),
      #|  ("BetaToken", 1),
      #|  ("GammaToken", 2),
      #|  ("DeltaToken", 3),
      #|]
    ),
  )
}

///|
test "extract_raw_pairs supports direct match with RawKind arms and with-without-fn syntax" {
  let src =
    #|///|
    #|pub impl @seam.ToRawKind for SyntaxKind with to_raw(self) {
    #|  match self {
    #|    OpenTag => @seam.RawKind(10)
    #|    CloseTag => RawKind(11)
    #|  }
    #|}
  let pairs = extract_raw_pairs(src)
  debug_inspect(pairs, content="[(\"OpenTag\", 10), (\"CloseTag\", 11)]")
}

///|
test "extract_raw_pairs ignores comments and unrelated impls" {
  let src =
    #|// Top-level comment: CommentKind => 777
    #|/// Doc comment: DocKind => 888
    #|
    #|///|
    #|pub impl @seam.ToRawKind for OtherKind with fn to_raw(self) {
    #|  match self {
    #|    OtherA => @seam.RawKind(100)
    #|    OtherB => 101
    #|  }
    #|}
    #|
    #|///|
    #|pub impl OtherTrait for SyntaxKind with fn to_raw(self) {
    #|  match self {
    #|    WrongTrait => 200
    #|  }
    #|}
    #|
    #|///|
    #|pub impl @seam.ToRawKind for SyntaxKind with fn other_method(self) {
    #|  match self {
    #|    WrongMethod => 300
    #|  }
    #|}
    #|
    #|///|
    #|pub fn unrelated(x : SyntaxKind) -> Int32 {
    #|  match x {
    #|    HelperKind => 400
    #|  }
    #|}
    #|
    #|///|
    #|pub impl @seam.ToRawKind for SyntaxKind with fn to_raw(self) {
    #|  let n : Int32 = match self {
    #|    RealKind => 42
    #|  }
    #|  @seam.RawKind(n)
    #|}
  let pairs = extract_raw_pairs(src)
  debug_inspect(pairs, content="[(\"RealKind\", 42)]")
}
