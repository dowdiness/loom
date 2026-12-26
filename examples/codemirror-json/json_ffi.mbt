///|
/// Stateful incremental editor session wrapping a `@loom.Parser`,
/// `@seam.TreeExportSpec`, and a reused flat `Int32` export buffer.
///
/// Designed for direct JS object ownership (GC-managed, zero manual handle
/// table needed on `--target js`) while keeping hot-path methods (`apply_edits`,
/// `replace_source`, `export_tree`) free of JSON serialization.
pub struct JsonEditorSession {
  priv parser : @loom.Parser
  priv spec : @seam.TreeExportSpec
  priv mut snapshot : @loom.ParseSnapshot
  priv flat_buf : Array[Int32]
  priv mut last_top_id : Int32
  priv mut last_length : Int32
}

///|
pub fn JsonEditorSession::JsonEditorSession(
  initial_source : String,
) -> JsonEditorSession {
  let parser = @loom.Parser(initial_source, @json.json_language)
  let snapshot = parser.snapshot()
  {
    parser,
    spec: @json.json_tree_export_spec,
    snapshot,
    flat_buf: [],
    last_top_id: @json.json_tree_export_spec.top_id(),
    last_length: initial_source.length(),
  }
}

///|
fn[T] unwrap_or_abort(f : () -> T raise) -> T {
  f() catch {
    err => abort(@debug.to_string(err))
  }
}

///|
fn severity_to_string(sev : @diagnostic.DiagnosticSeverity) -> String {
  match sev {
    Error => "error"
    Warning => "warning"
    Info => "info"
    Hint => "hint"
  }
}

///|
fn label_style_to_string(style : @diagnostic.LabelStyle) -> String {
  match style {
    Primary => "primary"
    Secondary => "secondary"
  }
}

///|
fn applicability_to_string(app : @diagnostic.FixApplicability) -> String {
  match app {
    Always => "always"
    MaybeIncorrect => "maybeIncorrect"
  }
}

///|
fn diagnostics_to_json(
  diags : @loom.DiagnosticSet,
  source_id : @diagnostic.SourceId,
) -> Json {
  let items : Array[Json] = Array(capacity=diags.length())
  for diag in diags.items() {
    let labels : Array[Json] = []
    for label in diag.labels {
      if label.span.source_id != source_id {
        continue
      }
      let lobj : Map[String, Json] = Map([
        ("style", Json::string(label_style_to_string(label.style))),
        ("from", Json::number(label.span.range.start.value.to_double())),
        ("to", Json::number(label.span.range.end.value.to_double())),
      ])
      match label.message {
        Some(msg) => lobj.set("message", Json::string(msg))
        None => ()
      }
      labels.push(Json::object(lobj))
    }

    let @diagnostic.DiagnosticOrigin(origin) = diag.origin
    let obj : Map[String, Json] = Map([
      ("origin", Json::string(origin)),
      ("severity", Json::string(severity_to_string(diag.severity))),
      ("message", Json::string(diag.message)),
      ("labels", Json::array(labels)),
    ])
    match diag.code {
      Some(@diagnostic.DiagnosticCode(code)) =>
        obj.set("code", Json::string(code))
      None => ()
    }
    if !diag.notes.is_empty() {
      let notes : Array[Json] = Array(capacity=diag.notes.length())
      for note in diag.notes {
        notes.push(Json::string(note))
      }
      obj.set("notes", Json::array(notes))
    }
    if !diag.fixes.is_empty() {
      let fixes : Array[Json] = []
      for fix in diag.fixes {
        if fix.source_id != source_id {
          continue
        }
        let edits : Array[Json] = []
        for edit in fix.edits {
          edits.push(
            Json::object(
              Map([
                ("from", Json::number(edit.range.start.value.to_double())),
                ("to", Json::number(edit.range.end.value.to_double())),
                ("replacement", Json::string(edit.replacement)),
              ]),
            ),
          )
        }
        fixes.push(
          Json::object(
            Map([
              ("title", Json::string(fix.title)),
              (
                "applicability",
                Json::string(applicability_to_string(fix.applicability)),
              ),
              ("edits", Json::array(edits)),
            ]),
          ),
        )
      }
      if !fixes.is_empty() {
        obj.set("fixes", Json::array(fixes))
      }
    }
    items.push(Json::object(obj))
  }
  Json::array(items)
}

///|
#export_name("spec_json")
pub fn spec_json() -> String {
  @json.json_tree_export_spec.to_json().stringify()
}

///|
#export_name("create_session")
pub fn create_session(initial_source : String) -> JsonEditorSession {
  JsonEditorSession(initial_source)
}

///|
#export_name("apply_edits")
pub fn apply_edits(
  session : JsonEditorSession,
  starts : FixedArray[Int32],
  ends : FixedArray[Int32],
  texts : FixedArray[String],
) -> Int32 {
  let count = starts.length()
  if ends.length() != count || texts.length() != count {
    abort("apply_edits: starts, ends, and texts must have equal length")
  }
  let edits : Array[@text_change.Edit] = Array(capacity=count)
  for i in 0..<count {
    edits.push(@text_change.Edit::{
      start: starts[i],
      end: ends[i],
      text: texts[i],
    })
  }
  let old_length = session.snapshot.source.length()
  let change_set = unwrap_or_abort(() => {
    @text_change.ChangeSet::without_source(old_length~, edits=edits[:])
  })
  let next = unwrap_or_abort(() => session.parser.apply_changes(change_set))
  session.snapshot = next
  next.reuse_count
}

///|
#export_name("replace_source")
pub fn replace_source(session : JsonEditorSession, source : String) -> Unit {
  session.snapshot = session.parser.replace_source(source)
}

///|
#export_name("export_tree")
pub fn export_tree(session : JsonEditorSession) -> FixedArray[Int32] {
  let meta = unwrap_or_abort(() => {
    session.spec.export_flat_tree_into(
      session.snapshot.syntax,
      session.flat_buf,
    )
  })
  session.last_top_id = meta.top_id
  session.last_length = meta.length
  FixedArray::from_array(session.flat_buf)
}

///|
#export_name("tree_top_id")
pub fn tree_top_id(session : JsonEditorSession) -> Int32 {
  session.last_top_id
}

///|
#export_name("tree_length")
pub fn tree_length(session : JsonEditorSession) -> Int32 {
  session.last_length
}

///|
#export_name("diagnostics_json")
pub fn diagnostics_json(session : JsonEditorSession) -> String {
  diagnostics_to_json(session.snapshot.diagnostics, session.snapshot.source_id).stringify()
}
