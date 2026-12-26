///|
test "Token: TokenKinds::eof is EOF" {
  let eof : @token.Token = @loom.TokenKinds::eof()
  inspect(eof == @token.EOF, content="true")
  inspect(eof == @token.Lambda, content="false")
}
