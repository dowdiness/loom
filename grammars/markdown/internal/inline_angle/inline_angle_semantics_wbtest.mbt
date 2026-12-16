///|
fn unterminated_inline_comment_workload(repeat_count : Int32) -> String {
  let builder = StringBuilder::StringBuilder()
  builder.write_string("x ")
  for i = 0; i < repeat_count; i = i + 1 {
    builder.write_string("<!--x")
  }
  builder.write_char('\n')
  builder.to_string()
}

///|
test "unterminated inline comment index has one bounded lookup per candidate" {
  for repeat_count in [64, 256] {
    let source = unterminated_inline_comment_workload(repeat_count)
    let index = build_inline_angle_delimiter_index(source)
    let mut checks = 0
    for candidate = 0; candidate < repeat_count; candidate = candidate + 1 {
      let start = 2 + candidate * "<!--x".length()
      match index.angle_delimiters.get(start) {
        Some(snapshot) => {
          assert_eq(snapshot.comment_end, None)
          checks = checks + 1
        }
        None => fail("expected an indexed inline comment candidate")
      }
    }
    assert_eq(checks, repeat_count)
  }
}
