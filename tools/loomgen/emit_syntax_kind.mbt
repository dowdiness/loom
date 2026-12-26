///|
/// Emit `syntax_kind.mbt` — SyntaxKind enum with seam traits and @loom.SyntaxKinds.
fn capitalize(s : String) -> String {
  if s.length() == 0 {
    s
  } else {
    let first = s[0:1].to_owned().to_upper()
    first + s[1:].to_owned()
  }
}

///|
fn derive_kind_name(
  variant_name : String,
  role : SyntaxRole,
  kind_override : String?,
) -> String {
  match kind_override {
    Some(name) => name
    None =>
      match role {
        Keyword(s) => capitalize(s) + "Keyword"
        Punct(_) => variant_name + "Token"
        Ident => "IdentToken"
        Literal => variant_name + "Token"
        Trivia => variant_name + "Token"
        Delimiter => variant_name + "Token"
        ErrorToken => "ErrorToken"
        Eof => "EofToken"
        // Term roles — use variant name as-is for CST nodes
        Leaf | Node | ErrorNode | Root | View(_, _, _) => variant_name
      }
  }
}

///|
fn build_kind_entries(
  enum_decl : EnumDecl,
  registry : RawKindRegistry,
) -> Array[(String, Int32)] {
  let kinds : Array[(String, Int32)] = []
  let seen : @hashset.HashSet[String] = @hashset.HashSet([])
  let first_role : Map[String, SyntaxRole] = Map([])
  for variant in enum_decl.variants {
    let role = variant.role
    let kind_name = derive_kind_name(variant.name, role, variant.kind_override)
    if seen.contains(kind_name) {
      match first_role.get(kind_name) {
        Some(existing) => {
          let existing_is_trivia = existing is Trivia
          let existing_is_error = existing is ErrorToken
          let current_is_trivia = role is Trivia
          let current_is_error = role is ErrorToken
          if existing_is_trivia != current_is_trivia ||
            existing_is_error != current_is_error {
            abort(
              "conflicting IsTrivia/IsError classification for kind " +
              kind_name,
            )
          }
        }
        None => ()
      }
      continue
    }
    seen.insert(kind_name)
    first_role.set(kind_name, role)
    kinds.push((kind_name, registry.assign(kind_name)))
  }
  kinds
}

///|
fn emit_syntax_kind(
  token_kinds : Array[(String, Int32)],
  term_kinds : Array[(String, Int32)],
  trivia_set : @hashset.HashSet[String],
  error_set : @hashset.HashSet[String],
  root_node_name : String?,
  error_node_name : String?,
  retired_rawns : Array[Int32],
) -> String {
  let all = token_kinds + term_kinds
  let b = StringBuilder()

  b.write_string("///|\n")
  b.write_string("#derive(Debug, Eq)\npub(all) enum SyntaxKind {\n")
  for i = 0; i < all.length(); i = i + 1 {
    let (name, _) = all[i]
    let sep = if i == all.length() - 1 { "" } else { "\n" }
    b.write_string("  " + name + sep)
  }
  b.write_string("\n}\n\n")

  b.write_string("///|\n")
  b.write_string("pub impl Show for SyntaxKind with output(self, logger) {\n")
  b.write_string("  logger.write_string(@debug.to_string(self))\n")
  b.write_string("}\n\n")

  b.write_string("///|\n")
  b.write_string("pub fn SyntaxKind::is_token(self : SyntaxKind) -> Bool {\n")
  b.write_string("  match self {\n")
  for i = 0; i < token_kinds.length(); i = i + 1 {
    let (name, _) = token_kinds[i]
    let prefix = if i == 0 { "    " } else { "    | " }
    let suffix = if i == token_kinds.length() - 1 { " => true\n" } else { "\n" }
    b.write_string(prefix + name + suffix)
  }
  b.write_string("    _ => false\n")
  b.write_string("  }\n")
  b.write_string("}\n\n")

  b.write_string("///|\n")
  b.write_string(
    "pub impl @seam.ToRawKind for SyntaxKind with to_raw(self) {\n",
  )
  b.write_string("  let n : Int32 = match self {\n")
  for pair in all {
    let (name, raw) = pair
    b.write_string("    " + name + " => " + raw.to_string() + "\n")
  }
  b.write_string("  }\n")
  b.write_string("  @seam.RawKind(n)\n")
  b.write_string("}\n\n")

  b.write_string("///|\n")
  b.write_string(
    "pub impl @seam.FromRawKind for SyntaxKind with from_raw(raw) {\n",
  )
  b.write_string("  let @seam.RawKind(n) = raw\n")
  b.write_string("  match n {\n")
  for pair in all {
    let (name, raw) = pair
    b.write_string("    " + raw.to_string() + " => " + name + "\n")
  }
  b.write_string("    _ => abort(\"unknown raw kind: \" + n.to_string())\n")
  b.write_string("  }\n")
  b.write_string("}\n\n")

  let trivia_names = trivia_set.to_array()
  trivia_names.sort()
  let trivia_self = if trivia_names.length() == 0 { "_self" } else { "self" }
  b.write_string("///|\n")
  b.write_string(
    "pub impl @seam.IsTrivia for SyntaxKind with is_trivia(" +
    trivia_self +
    ") {\n",
  )
  if trivia_names.length() == 0 {
    b.write_string("  false\n")
  } else {
    let parts = trivia_names.map(fn(n) { "self == " + n })
    b.write_string("  " + parts.join(" || ") + "\n")
  }
  b.write_string("}\n\n")

  let error_names = error_set.to_array()
  error_names.sort()
  let error_self = if error_names.length() == 0 { "_self" } else { "self" }
  b.write_string("///|\n")
  b.write_string(
    "pub impl @seam.IsError for SyntaxKind with is_error(" +
    error_self +
    ") {\n",
  )
  if error_names.length() == 0 {
    b.write_string("  false\n")
  } else {
    let parts = error_names.map(fn(n) { "self == " + n })
    b.write_string("  " + parts.join(" || ") + "\n")
  }
  b.write_string("}\n")

  // @loom.SyntaxKinds (emitted when both a root node and an error kind exist)
  let syntax_error_name : String? = match error_node_name {
    Some(name) => Some(name)
    None =>
      if error_set.contains("ErrorToken") {
        Some("ErrorToken")
      } else {
        None
      }
  }
  match (root_node_name, syntax_error_name) {
    (Some(root_name), Some(err_name)) => {
      b.write_string("\n///|\n")
      b.write_string(
        "pub impl @loom.SyntaxKinds for SyntaxKind with root() {\n",
      )
      b.write_string("  " + root_name + "\n")
      b.write_string("}\n\n")
      b.write_string("///|\n")
      b.write_string(
        "pub impl @loom.SyntaxKinds for SyntaxKind with error() {\n",
      )
      b.write_string("  " + err_name + "\n")
      b.write_string("}\n")
      if trivia_names.length() > 0 {
        b.write_string("\n///|\n")
        b.write_string(
          "pub impl @loom.SyntaxKinds for SyntaxKind with trivia_kinds() {\n",
        )
        b.write_string("  [" + trivia_names.join(", ") + "]\n")
        b.write_string("}\n")
      }
    }
    _ => ()
  }

  b.write_string("\n///|\n")
  b.write_string(
    "pub extend SyntaxKind with @dowdiness/seam.FromRawKind::{from_raw}\n\n",
  )
  b.write_string("///|\n")
  b.write_string(
    "pub extend SyntaxKind with @dowdiness/seam.IsError::{is_error}\n\n",
  )
  b.write_string("///|\n")
  b.write_string(
    "pub extend SyntaxKind with @dowdiness/seam.IsTrivia::{is_trivia}\n\n",
  )
  b.write_string("///|\n")
  b.write_string(
    "pub extend SyntaxKind with @dowdiness/seam.ToRawKind::{to_raw}\n\n",
  )
  b.write_string("///|\n")
  b.write_string("pub extend SyntaxKind with Show::{output, to_string}\n")

  // Tombstoned raw numbers — persisted so future --seed runs can block reuse.
  if retired_rawns.length() > 0 {
    b.write_string("\n// #loom.retired: ")
    let parts = retired_rawns.map(fn(r) { r.to_string() })
    b.write_string(parts.join(", "))
    b.write_string("\n")
  }

  b.to_string()
}
