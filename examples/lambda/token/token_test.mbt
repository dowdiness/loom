///|
test "Token: TokenKinds::trivia includes Whitespace only" {
  let trivia : ReadOnlyArray[@token.Token] = @loom.TokenKinds::trivia()
  inspect(trivia.contains(@token.Whitespace), content="true")
  inspect(trivia.contains(@token.Lambda), content="false")
}

///|
test "Token: TokenKinds::eof is EOF" {
  let eof : @token.Token = @loom.TokenKinds::eof()
  inspect(eof == @token.EOF, content="true")
  inspect(eof == @token.Lambda, content="false")
}
