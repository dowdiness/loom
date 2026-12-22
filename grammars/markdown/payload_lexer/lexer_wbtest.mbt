///|
fn assert_heading_payload(
  source : String,
  expected : Int32,
  width : Int32,
) -> Unit raise {
  match step_lex(source, 0) {
    @loom.LexStep::Token(HeadingMarker(level), len~) => {
      inspect(level, content=expected.to_string())
      inspect(len, content=width.to_string())
    }
    _ => fail("expected produced heading token")
  }
}

///|
test "generated heading payload levels" {
  assert_heading_payload("# ", 1, 2)
  assert_heading_payload("## ", 2, 3)
}

///|
test "generated payload offsets remain absolute after a prefix" {
  match step_lex("prefix abc", 7) {
    @loom.LexStep::Token(OffsetWord(start), len~) => {
      inspect(start, content="710")
      inspect(len, content="3")
    }
    _ => fail("expected produced offset token")
  }
  match step_lex("😈prefix abc", 9) {
    @loom.LexStep::Token(OffsetWord(start), len~) => {
      inspect(start, content="912")
      inspect(len, content="3")
    }
    _ => fail("expected produced non-BMP offset token")
  }
}

///|
fn assert_fence_payload(
  source : String,
  expected : String,
  width : Int32,
) -> Unit raise {
  match step_lex(source, 0) {
    @loom.LexStep::Token(CodeFenceOpen(length, text), len~) => {
      inspect(length, content="3")
      inspect(text, content=expected)
      inspect(len, content=width.to_string())
    }
    _ => fail("expected produced fence token")
  }
}

///|
test "generated fence payload preserves info and length" {
  assert_fence_payload("```\n", "", 3)
  assert_fence_payload("```python\n", "python", 9)
  assert_fence_payload("```😈\n", "😈", 5)
}
