///|
fn repeated_payload_input(unit : String, count : Int32) -> String {
  let builder = StringBuilder()
  for _ in 0..<count {
    builder.write_string(unit)
  }
  builder.to_string()
}

///|
const PAYLOAD_UNIT = "### heading ```lang\n"

///|
fn payload_lexer_input() -> String {
  repeated_payload_input(PAYLOAD_UNIT, 1024)
}

///|
fn payload_lexer() -> @loom.Lexer[@payload.Token] {
  @loom.Lexer::Batch(fn(source, _source_id) {
    let tokens : Array[@loom.TokenInfo[@payload.Token]] = []
    let mut pos : Int32 = 0
    let total = source.length()
    while pos < total {
      match @payload.step_lex(source, pos) {
        @loom.LexStep::Token(tok, len~) => {
          tokens.push(@loom.TokenInfo(tok, len~))
          pos += len
        }
        @loom.LexStep::Invalid(offset~, len~, ..) => {
          let step_len = offset + len
          tokens.push(@loom.TokenInfo(@loom.TokenKinds::error(), len=step_len))
          pos += step_len
        }
        @loom.LexStep::Incomplete(..) => {
          tokens.push(
            @loom.TokenInfo(@loom.TokenKinds::error(), len=total - pos),
          )
          pos = total
        }
        @loom.LexStep::UnexpectedChar(..) => {
          let len = @loom.LexCursor(source, base=pos).next_cu_len(0)
          tokens.push(@loom.TokenInfo(@loom.TokenKinds::error(), len~))
          pos += len
        }
      }
    }
    @loom.LexResult(tokens[:])
  })
}

///|
test "payload benchmark input preserves repeated fence boundaries" {
  let result = payload_lexer().lex(
    payload_lexer_input(),
    source_id=@diagnostic.SourceId("payload-lexer-baseline"),
  )
  let mut code_fence_count = 0
  for info in result.tokens() {
    match info.token {
      @payload.Token::CodeFenceOpen(_, _) => code_fence_count += 1
      _ => ()
    }
  }
  assert_eq(code_fence_count, 1024)
}

///|
test "payload generated lexer: full stateless lex" (b : @bench.T) {
  let source = payload_lexer_input()
  let lexer = payload_lexer()
  let source_id = @diagnostic.SourceId("payload-lexer-baseline")
  b.bench(() => {
    let result = lexer.lex(source, source_id~)
    b.keep(result.tokens().length())
  })
}
