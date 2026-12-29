///|
fn proj_offset(value : Int32) -> TextOffset {
  try! TextOffset(value)
}

///|
fn proj_range(start : Int32, end : Int32) -> TextRange {
  try! TextRange::from_offsets(start, end)
}

///|
test "TextOffset::shift and TextRange::shift distinguish Int32 overflow from negative offsets" {
  let res_max_plus_1 : Result[TextOffset, DiagnosticBuildError] = Ok(
    proj_offset(2147483647).shift(1),
  ) catch {
    e => Err(e)
  }
  assert_eq(res_max_plus_1, Err(TextOffsetOverflow(2147483647, 1)))

  let res_large_sum : Result[TextOffset, DiagnosticBuildError] = Ok(
    proj_offset(1000000000).shift(2000000000),
  ) catch {
    e => Err(e)
  }
  assert_eq(res_large_sum, Err(TextOffsetOverflow(1000000000, 2000000000)))

  let res_max_max : Result[TextOffset, DiagnosticBuildError] = Ok(
    proj_offset(2147483647).shift(2147483647),
  ) catch {
    e => Err(e)
  }
  assert_eq(res_max_max, Err(TextOffsetOverflow(2147483647, 2147483647)))

  let res_zero_min : Result[TextOffset, DiagnosticBuildError] = Ok(
    proj_offset(0).shift(-2147483648),
  ) catch {
    e => Err(e)
  }
  assert_eq(res_zero_min, Err(NegativeTextOffset(-2147483648)))

  let res_one_min : Result[TextOffset, DiagnosticBuildError] = Ok(
    proj_offset(1).shift(-2147483648),
  ) catch {
    e => Err(e)
  }
  assert_eq(res_one_min, Err(NegativeTextOffset(-2147483647)))

  let res_range_overflow : Result[TextRange, DiagnosticBuildError] = Ok(
    proj_range(5, 2147483647).shift(1, after=proj_offset(10)),
  ) catch {
    e => Err(e)
  }
  assert_eq(res_range_overflow, Err(TextOffsetOverflow(2147483647, 1)))
}

///|
test "OffsetProjection projects labels and fixes across UTF-16 surrogate prefix and preserves foreign sources" {
  let host_src = SourceId("host.md")
  let local_src = SourceId("embedded.json")
  let foreign_src = SourceId("schema.json")
  let host_text = "😀 foo bar"
  let proj = OffsetProjection(host_src, proj_offset(3))

  assert_eq(try! proj.map_offset(proj_offset(0)), proj_offset(3))
  assert_eq(try! proj.map_range(proj_range(0, 3)), proj_range(3, 6))

  let local_fix = try! DiagnosticFix(
    local_src,
    title="replace foo",
    applicability=Always,
    edits=[TextReplacement(proj_range(0, 3), "baz")][:],
  )
  let foreign_fix = try! DiagnosticFix(
    foreign_src,
    title="update schema",
    edits=[TextReplacement(proj_range(1, 2), "x")][:],
  )
  let diag = Diagnostic(
    origin=DiagnosticOrigin("json"),
    severity=Error,
    code=DiagnosticCode("E001"),
    message="unexpected token",
    labels=[
        DiagnosticLabel(Primary, SourceSpan(local_src, proj_range(0, 3))),
        DiagnosticLabel(
          Secondary,
          SourceSpan(foreign_src, proj_range(10, 12)),
          message="declared here",
        ),
      ][:],
    notes=["check syntax"][:],
    fixes=[local_fix, foreign_fix][:],
  )

  let projected = try! diag.project(local_src, proj)
  assert_eq(projected.labels.length(), 2)
  assert_eq(projected.labels[0].span, SourceSpan(host_src, proj_range(3, 6)))
  assert_eq(
    projected.labels[1].span,
    SourceSpan(foreign_src, proj_range(10, 12)),
  )
  assert_eq(projected.fixes.length(), 2)
  assert_eq(projected.fixes[0].source_id, host_src)
  assert_eq(projected.fixes[1], foreign_fix)
  assert_eq(try! projected.fixes[0].apply(host_src, host_text), "😀 baz bar")
}

///|
/// Test-only multi-hunk projection representing Markdown blockquote text
/// `"> ab\n> cd"` (host len 9) stripped to `"ab\ncd"` (local len 5):
/// - Hunk 0: local `[0, 3)` (`"ab\n"`) -> host `[2, 5)`
/// - Hunk 1: local `[3, 5)` (`"cd"`)   -> host `[7, 9)`
priv struct BlockquoteProjection {
  host : SourceId
  prefix : String
  hunks : Array[(Int32, Int32, Int32)] // (local_start, host_start, length)
}

///|
fn BlockquoteProjection::map_point(
  self : BlockquoteProjection,
  offset : Int32,
  prefer_end : Bool,
) -> Int32? {
  if !prefer_end {
    for hunk in self.hunks {
      let (ls, hs, len) = hunk
      if offset >= ls && offset < ls + len {
        return Some(hs + (offset - ls))
      }
    }
  }
  for hunk in self.hunks {
    let (ls, hs, len) = hunk
    if offset >= ls && offset <= ls + len {
      return Some(hs + (offset - ls))
    }
  }
  None
}

///|
fn rewrite_newlines(text : String, prefix : String) -> String {
  text.replace_all(old="\n", new="\n" + prefix)
}

///|
impl TextProjection for BlockquoteProjection with fn verify_source(
  _self,
  local_source~,
  host_source~,
) {
  let _ = (local_source, host_source)
  true
}

///|
impl TextProjection for BlockquoteProjection with fn host_source(self) {
  self.host
}

///|
impl TextProjection for BlockquoteProjection with fn map_range_lossy(
  self,
  range,
) {
  let s = range.start.value
  let e = range.end.value
  if s == e {
    match self.map_point(s, false) {
      Some(h) => Some(TextRange::at(TextOffset(h)))
      None => None
    }
  } else {
    match (self.map_point(s, false), self.map_point(e, true)) {
      (Some(hs), Some(he)) => Some(TextRange::from_offsets(hs, he))
      _ => None
    }
  }
}

///|
impl TextProjection for BlockquoteProjection with fn map_edit_exact(self, edit) {
  let s = edit.range.start.value
  let e = edit.range.end.value
  let rewritten = rewrite_newlines(edit.replacement, self.prefix)
  if s == e {
    match self.map_point(s, false) {
      Some(h) => Some(TextReplacement(TextRange::at(TextOffset(h)), rewritten))
      None => None
    }
  } else {
    for idx = 0; idx < self.hunks.length(); idx = idx + 1 {
      let (ls, hs, len) = self.hunks[idx]
      let le = ls + len
      if s >= ls && e <= le {
        // Deleting/replacing up to the trailing '\n' of a non-final hunk always
        // consumes the next line's stripped blockquote prefix because
        // `rewrite_newlines` already inserts `prefix` after every '\n'.
        if e == le && idx + 1 < self.hunks.length() {
          let (_, next_hs, _) = self.hunks[idx + 1]
          return Some(
            TextReplacement(
              TextRange::from_offsets(hs + (s - ls), next_hs),
              rewritten,
            ),
          )
        }
        return Some(
          TextReplacement(
            TextRange::from_offsets(hs + (s - ls), hs + (e - ls)),
            rewritten,
          ),
        )
      }
    }
    None
  }
}

///|
test "BlockquoteProjection protects host syntax on newline insertion, newline deletion, and heading injection" {
  let host_src = SourceId("doc.md")
  let local_src = SourceId("quote-block")
  let host_text = "> ab\n> cd"
  let proj : BlockquoteProjection = {
    host: host_src,
    prefix: "> ",
    hunks: [(0, 2, 3), (3, 7, 2)],
  }

  // Zero-width spans: start (0 -> 2), internal seam (3 -> 7), EOF (5 -> 9), OOB (6 -> None)
  assert_eq(
    try! SourceSpan(local_src, TextRange::at(proj_offset(0))).project(
      local_src, proj,
    ),
    Some(SourceSpan(host_src, TextRange::at(proj_offset(2)))),
  )
  assert_eq(
    try! SourceSpan(local_src, TextRange::at(proj_offset(3))).project(
      local_src, proj,
    ),
    Some(SourceSpan(host_src, TextRange::at(proj_offset(7)))),
  )
  assert_eq(
    try! SourceSpan(local_src, TextRange::at(proj_offset(5))).project(
      local_src, proj,
    ),
    Some(SourceSpan(host_src, TextRange::at(proj_offset(9)))),
  )
  assert_eq(
    try! SourceSpan(local_src, TextRange::at(proj_offset(6))).project(
      local_src, proj,
    ),
    None,
  )

  // Case A: replacing "cd" with "X\nY" preserves "> " on the new line
  let fix_a = try! DiagnosticFix(
    local_src,
    title="split cd",
    edits=[TextReplacement(proj_range(3, 5), "X\nY")][:],
  )
  let proj_a = (try! fix_a.project(local_src, proj)).unwrap()
  assert_eq(try! proj_a.apply(host_src, host_text), "> ab\n> X\n> Y")

  // Case B: deleting local newline [2, 3) consumes "\n> " so host stays "> abcd"
  let fix_b = try! DiagnosticFix(
    local_src,
    title="join lines",
    edits=[TextReplacement(proj_range(2, 3), "")][:],
  )
  let proj_b = (try! fix_b.project(local_src, proj)).unwrap()
  assert_eq(try! proj_b.apply(host_src, host_text), "> abcd")

  // Case C: inserting "\n# Heading\n" after "a" stays inside blockquote
  let fix_c = try! DiagnosticFix(
    local_src,
    title="insert heading",
    edits=[TextReplacement(proj_range(1, 1), "\n# Heading\n")][:],
  )
  let proj_c = (try! fix_c.project(local_src, proj)).unwrap()
  assert_eq(
    try! proj_c.apply(host_src, host_text),
    "> a\n> # Heading\n> b\n> cd",
  )

  // Case D: replacing up to trailing '\n' with "B\n" does not double "> "
  let fix_d = try! DiagnosticFix(
    local_src,
    title="replace ending with newline",
    edits=[TextReplacement(proj_range(1, 3), "B\n")][:],
  )
  let proj_d = (try! fix_d.project(local_src, proj)).unwrap()
  assert_eq(try! proj_d.apply(host_src, host_text), "> aB\n> cd")

  // Case E: UTF-16 surrogate pair emoji followed by '\n' is preserved intact
  let fix_e = try! DiagnosticFix(
    local_src,
    title="insert emoji line",
    edits=[TextReplacement(proj_range(1, 1), "😀\n")][:],
  )
  let proj_e = (try! fix_e.project(local_src, proj)).unwrap()
  assert_eq(try! proj_e.apply(host_src, host_text), "> a😀\n> b\n> cd")

  // Cross-hunk fix [1, 4) and partial-atomic multi-edit fix are still dropped
  let cross_hunk_fix = try! DiagnosticFix(
    local_src,
    title="replace across newline",
    edits=[TextReplacement(proj_range(1, 4), "Z")][:],
  )
  let partial_atomic_fix = try! DiagnosticFix(
    local_src,
    title="atomic multi-edit",
    edits=[
        TextReplacement(proj_range(0, 1), "A"),
        TextReplacement(proj_range(2, 4), "B"),
      ][:],
  )
  let diag = Diagnostic(
    origin=DiagnosticOrigin("embedded"),
    severity=Warning,
    message="cross-line issue",
    labels=[
        DiagnosticLabel(Primary, SourceSpan(local_src, proj_range(1, 4))),
        DiagnosticLabel(
          Secondary,
          SourceSpan(local_src, TextRange::at(proj_offset(6))),
        ),
      ][:],
    fixes=[fix_a, cross_hunk_fix, partial_atomic_fix][:],
  )
  let projected = try! diag.project(local_src, proj)
  assert_eq(projected.labels.length(), 1)
  assert_eq(projected.labels[0].span, SourceSpan(host_src, proj_range(3, 8)))
  assert_eq(projected.fixes.length(), 1)
  assert_eq(projected.fixes[0].title, "split cd")
}

///|
/// Test-only non-linear projection for an escaped JSON string literal in host
/// source, mapping each local offset `0..=local_len` to its exact host offset
/// and escaping `"` / `\` / `\n` in replacement text.
priv struct EscapedJsonStringProjection {
  host : SourceId
  local_to_host : Array[Int32]
}

///|
fn escape_json_string_content(text : String) -> String {
  let encoded = Json::string(text).stringify()
  encoded[1:encoded.length() - 1].to_owned()
}

///|
impl TextProjection for EscapedJsonStringProjection with fn verify_source(
  _self,
  local_source~,
  host_source~,
) {
  let _ = (local_source, host_source)
  true
}

///|
impl TextProjection for EscapedJsonStringProjection with fn host_source(self) {
  self.host
}

///|
impl TextProjection for EscapedJsonStringProjection with fn map_range_lossy(
  self,
  range,
) {
  let s = range.start.value
  let e = range.end.value
  if s < 0 || e >= self.local_to_host.length() {
    return None
  }
  Some(TextRange::from_offsets(self.local_to_host[s], self.local_to_host[e]))
}

///|
impl TextProjection for EscapedJsonStringProjection with fn map_edit_exact(
  self,
  edit,
) {
  match TextProjection::map_range_lossy(self, edit.range) {
    Some(host_range) =>
      Some(
        TextReplacement(
          host_range,
          escape_json_string_content(edit.replacement),
        ),
      )
    None => None
  }
}

///|
test "non-linear escaped JSON string projection maps spans and escapes replacement text" {
  let host_src = SourceId("config.json")
  let local_src = SourceId("embedded-expr")
  // Host:  `"a \"b\""` (indices: 0:'"', 1:'a', 2:' ', 3:'\', 4:'"', 5:'b', 6:'\', 7:'"', 8:'"')
  // Local: `a "b"`     (indices: 0:'a', 1:' ', 2:'"', 3:'b', 4:'"')
  let host_text = "\"a \\\"b\\\"\""
  let proj : EscapedJsonStringProjection = {
    host: host_src,
    local_to_host: [1, 2, 3, 5, 6, 8],
  }

  let fix = try! DiagnosticFix(
    local_src,
    title="replace b with x\"y\\z",
    edits=[TextReplacement(proj_range(3, 4), "x\"y\\z")][:],
  )
  let diag = Diagnostic(
    origin=DiagnosticOrigin("dsl"),
    severity=Error,
    message="invalid identifier",
    labels=[DiagnosticLabel(Primary, SourceSpan(local_src, proj_range(2, 5)))][:],
    fixes=[fix][:],
  )
  let projected = try! diag.project(local_src, proj)
  // Local [2, 5) (`"b"`) maps to host [3, 8) (`\"b\"`)
  assert_eq(projected.labels[0].span, SourceSpan(host_src, proj_range(3, 8)))
  // Applying projected fix escapes `"` and `\` to keep host JSON valid
  assert_eq(
    try! projected.fixes[0].apply(host_src, host_text),
    "\"a \\\"x\\\"y\\\\z\\\"\"",
  )

  // Emoji (UTF-16 surrogate pair) and tab control character are escaped properly
  let fix_emoji_tab = try! DiagnosticFix(
    local_src,
    title="replace b with emoji and tab",
    edits=[TextReplacement(proj_range(3, 4), "😀\t")][:],
  )
  let proj_emoji_tab = (try! fix_emoji_tab.project(local_src, proj)).unwrap()
  assert_eq(
    try! proj_emoji_tab.apply(host_src, host_text),
    "\"a \\\"😀\\t\\\"\"",
  )
}

///|
priv struct CollapsingProjection {
  host : SourceId
}

///|
impl TextProjection for CollapsingProjection with fn verify_source(
  _self,
  local_source~,
  host_source~,
) {
  let _ = (local_source, host_source)
  true
}

///|
impl TextProjection for CollapsingProjection with fn host_source(self) {
  self.host
}

///|
impl TextProjection for CollapsingProjection with fn map_range_lossy(
  _self,
  _range,
) {
  Some(TextRange::from_offsets(0, 2))
}

///|
impl TextProjection for CollapsingProjection with fn map_edit_exact(_self, edit) {
  Some(TextReplacement(TextRange::from_offsets(0, 2), edit.replacement))
}

///|
test "broken custom TextProjection raises InvalidProjectedFix on overlapping edits" {
  let host_src = SourceId("host")
  let local_src = SourceId("local")
  let fix = try! DiagnosticFix(
    local_src,
    title="two edits",
    edits=[
        TextReplacement(proj_range(0, 1), "a"),
        TextReplacement(proj_range(3, 4), "b"),
      ][:],
  )
  let diag = Diagnostic(
    origin=DiagnosticOrigin("test"),
    severity=Error,
    message="bad",
    fixes=[fix][:],
  )
  let proj : CollapsingProjection = { host: host_src, }
  let res : Result[Diagnostic, DiagnosticProjectionError] = Ok(
    diag.project(local_src, proj),
  ) catch {
    e => Err(e)
  }
  assert_eq(
    res,
    Err(
      DiagnosticProjectionError::InvalidProjectedFix(
        DiagnosticFixError::OverlappingEdits(proj_range(0, 2), proj_range(0, 2)),
      ),
    ),
  )
}

///|
priv struct ReversingProjection {
  host : SourceId
}

///|
impl TextProjection for ReversingProjection with fn verify_source(
  _self,
  local_source~,
  host_source~,
) {
  let _ = (local_source, host_source)
  true
}

///|
impl TextProjection for ReversingProjection with fn host_source(self) {
  self.host
}

///|
impl TextProjection for ReversingProjection with fn map_range_lossy(
  _self,
  range,
) {
  Some(range)
}

///|
impl TextProjection for ReversingProjection with fn map_edit_exact(_self, edit) {
  if edit.range == proj_range(0, 1) {
    Some(TextReplacement(proj_range(2, 3), edit.replacement))
  } else if edit.range == proj_range(2, 3) {
    Some(TextReplacement(proj_range(0, 1), edit.replacement))
  } else {
    Some(edit)
  }
}

///|
test "order-reversing custom TextProjection raises NonMonotonicProjectedFix instead of silently sorting" {
  let host_src = SourceId("host")
  let local_src = SourceId("local")
  let fix = try! DiagnosticFix(
    local_src,
    title="swap",
    edits=[
        TextReplacement(proj_range(0, 1), "X"),
        TextReplacement(proj_range(2, 3), "Y"),
      ][:],
  )
  let diag = Diagnostic(
    origin=DiagnosticOrigin("test"),
    severity=Error,
    message="order reversal",
    fixes=[fix][:],
  )
  let proj : ReversingProjection = { host: host_src, }
  let res : Result[Diagnostic, DiagnosticProjectionError] = Ok(
    diag.project(local_src, proj),
  ) catch {
    e => Err(e)
  }
  assert_eq(
    res,
    Err(
      DiagnosticProjectionError::NonMonotonicProjectedFix(
        proj_range(2, 3),
        proj_range(0, 1),
      ),
    ),
  )
}

///|
test "OffsetProjection propagates TextOffsetOverflow via DiagnosticProjectionError::Build" {
  let host_src = SourceId("host")
  let local_src = SourceId("local")
  let proj = OffsetProjection(host_src, proj_offset(2147483640))
  let diag = Diagnostic(
    origin=DiagnosticOrigin("test"),
    severity=Error,
    message="overflow",
    labels=[DiagnosticLabel(Primary, SourceSpan(local_src, proj_range(0, 20)))][:],
  )
  let res : Result[Diagnostic, DiagnosticProjectionError] = Ok(
    diag.project(local_src, proj),
  ) catch {
    e => Err(e)
  }
  assert_eq(
    res,
    Err(
      DiagnosticProjectionError::Build(
        DiagnosticBuildError::TextOffsetOverflow(20, 2147483640),
      ),
    ),
  )
}

///|
test "OffsetProjection::verify_source checks bounds, UTF-16 boundaries, and exact slice equality" {
  let proj = OffsetProjection(SourceId("host"), TextOffset(1))
  assert_true(
    TextProjection::verify_source(
      proj,
      local_source="a;"[:],
      host_source="[a;]"[:],
    ),
  )
  assert_false(
    TextProjection::verify_source(
      proj,
      local_source="a;"[:],
      host_source="[b;]"[:],
    ),
  )
  assert_false(
    TextProjection::verify_source(
      proj,
      local_source="a;"[:],
      host_source="x"[:],
    ),
  )
  // Empty slice splitting a surrogate pair at offset 1 in "😀"
  assert_false(
    TextProjection::verify_source(
      proj,
      local_source=""[:],
      host_source="😀"[:],
    ),
  )
  assert_true(
    TextProjection::verify_source(proj, local_source=""[:], host_source="ab"[:]),
  )
}
