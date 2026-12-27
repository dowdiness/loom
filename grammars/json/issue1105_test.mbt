///|
fn assert_json_edit_matches_full(
  old_src : String,
  start : Int32,
  end : Int32,
  text : String,
  label : String,
) -> Unit raise {
  let changes = @text_change.ChangeSet::replace(
    old_length=old_src.length(),
    start~,
    end~,
    text~,
  )
  @testing.assert_draft_and_apply_match_full_parse(
    old_src,
    changes,
    @json.json_language,
    label~,
  )
}

///|
test "issue #1105: JSON keyword completion (tru/fals/nul)" {
  assert_json_edit_matches_full("tru", 3, 3, "e", "tru->true")
  assert_json_edit_matches_full("fals", 4, 4, "e", "fals->false")
  assert_json_edit_matches_full("nul", 3, 3, "l", "nul->null")
}

///|
test "issue #1105: JSON number exponent and decimal completion" {
  assert_json_edit_matches_full("1e+", 3, 3, "2", "1e+->1e+2")
  assert_json_edit_matches_full("1e", 2, 2, "2", "1e->1e2")
  assert_json_edit_matches_full("1", 1, 1, "2", "1->12")
  assert_json_edit_matches_full("1.", 2, 2, "2", "1.->1.2")
}

///|
test "issue #1105: JSON keyword and number completion inside object/array" {
  assert_json_edit_matches_full("{\"a\": tru}", 9, 9, "e", "object tru->true")
  assert_json_edit_matches_full("[1, fals, 2]", 8, 8, "e", "array fals->false")
  assert_json_edit_matches_full("{\"x\": 1e+}", 9, 9, "2", "object 1e+->1e+2")
  assert_json_edit_matches_full("[1.]", 3, 3, "5", "array 1.->1.5")
}

///|
test "contract: json_step_lexer satisfies differential suffix invariance" {
  let samples = [
    "true", "tru", "trux", "false", "fals", "falsx", "null", "nul", "nulx", "123",
    "1.", "1.2", "1e", "1e+", "1e+2", "-0.5e-10", "\"hello\\n\\u0041\"", "\"unterminated",
    "   \t\n", "{", "}", "[", "]", ":", ",", "-", "@",
  ]
  for sample in samples {
    ignore(
      @testing.assert_stateless_lookahead_sound(
        @json.json_step_lexer,
        sample,
        label="json:" + sample,
      ),
    )
  }
}
