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
  @loom.Lexer::whole_source(fn(source, emit) {
    let mut pos : Int32 = 0
    let total = source.length()
    while pos < total {
      match @payload.step_lex(source, pos) {
        @loom.LexStep::Token(tok, len~) => {
          emit.token(tok, len~)
          pos += len
        }
        @loom.LexStep::Invalid(offset~, len~, message~) => {
          emit.invalid(offset~, len~, message~)
          pos += offset + len
        }
        @loom.LexStep::Incomplete(expected~) => {
          emit.incomplete(expected~)
          pos = total
        }
        @loom.LexStep::UnexpectedChar(message~) => {
          let len = @loom.LexCursor(source, base=pos).next_cu_len(0)
          emit.invalid(offset=0, len~, message~)
          pos += len
        }
      }
    }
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
