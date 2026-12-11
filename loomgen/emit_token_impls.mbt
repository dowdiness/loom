///|
/// Emit `token_impls.g.mbt` — Show, IsTrivia, IsEof, ToRawKind, and @loom.TokenKinds for Token.

///|
/// Escape special characters for MoonBit string literal embedding.
fn escape_string(s : String) -> String {
  let b = StringBuilder()
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i:i + 1].to_owned()
    match c {
      "\"" => b.write_string("\\\"")
      "\\" => b.write_string("\\\\")
      "\n" => b.write_string("\\n")
      "\r" => b.write_string("\\r")
      "\t" => b.write_string("\\t")
      _ => b.write_string(c)
    }
  }
  b.to_string()
}

///|
fn kind_name_to_raw(
  kinds : Array[(String, Int32)],
  kind_name : String,
) -> Int32 {
  for i = 0; i < kinds.length(); i = i + 1 {
    let (kn, raw) = kinds[i]
    if kn == kind_name {
      return raw
    }
  }
  abort("kind not found: " + kind_name)
}

///|
fn to_lowercase_first(s : String) -> String {
  if s.length() == 0 {
    s
  } else {
    let first = s[0:1].to_owned().to_lower()
    first + s[1:].to_owned()
  }
}

///|
/// Generate the match arm pattern for a variant.
/// `for_show`: if true, single-String ErrorToken variants bind `msg`.
fn pattern_for(variant : VariantDecl, for_show : Bool) -> String {
  if variant.arg_count == 0 {
    return variant.name
  }
  if for_show &&
    variant.display is None &&
    variant.role is ErrorToken &&
    variant.single_string_arg {
    return variant.name + "(msg)"
  }
  let parts : Array[String] = []
  for i = 0; i < variant.arg_count; i = i + 1 {
    parts.push("_")
  }
  variant.name + "(" + parts.join(", ") + ")"
}

///|
/// Returns the full RHS expression for the Show match arm (the part after `=>`).
fn show_expr_for(variant : VariantDecl) -> String {
  match variant.display {
    Some(text) => "\"" + escape_string(text) + "\""
    None =>
      match variant.role {
        ErrorToken if variant.single_string_arg =>
          "\"<error: \" + msg + \">\""
        _ => "\"" + escape_string(show_literal_for(variant)) + "\""
      }
  }
}

///|
fn show_literal_for(variant : VariantDecl) -> String {
  match variant.display {
    Some(text) => text
    None =>
      match variant.role {
        Keyword(s) => s
        Punct(s) => s
        Ident => "<ident>"
        Literal => "<int>"
        Trivia => to_lowercase_first(variant.name)
        Delimiter => to_lowercase_first(variant.name)
        ErrorToken => "<error>"
        Eof => "EOF"
        Leaf | Node | ErrorNode | Root | View(_, _, _) =>
          abort("term variant in token enum: " + variant.name)
      }
  }
}

///|
fn emit_token_impls(
  token_enum : EnumDecl,
  token_kinds : Array[(String, Int32)],
) -> String {
  let annotated = token_enum.variants
  let b = StringBuilder()

  // Show
  b.write_string("///|\n")
  b.write_string("pub impl Show for " + token_enum.name)
  b.write_string(" with output(self, logger) {\n")
  b.write_string("  logger.write_string(\n")
  b.write_string("    match self {\n")
  for v in annotated {
    let pat = pattern_for(v, true)
    let expr = show_expr_for(v)
    b.write_string("      " + pat + " => " + expr + "\n")
  }
  b.write_string("    },\n")
  b.write_string("  )\n")
  b.write_string("}\n\n")

  // IsTrivia
  let trivia_variants = annotated.filter(fn(v) { v.role is Trivia })
  let trivia_self = if trivia_variants.length() == 0 { "_self" } else { "self" }
  b.write_string("///|\n")
  b.write_string("pub impl @seam.IsTrivia for " + token_enum.name)
  b.write_string(" with is_trivia(" + trivia_self + ") {\n")
  if trivia_variants.length() == 0 {
    b.write_string("  false\n")
  } else {
    b.write_string("  match self {\n")
    for v in trivia_variants {
      let pat = pattern_for(v, false)
      b.write_string("    " + pat + " => true\n")
    }
    b.write_string("    _ => false\n")
    b.write_string("  }\n")
  }
  b.write_string("}\n\n")

  // IsEof
  let eof_variants = annotated.filter(fn(v) { v.role is Eof })
  let eof_self = if eof_variants.length() == 0 { "_self" } else { "self" }
  b.write_string("///|\n")
  b.write_string("pub impl @seam.IsEof for " + token_enum.name)
  b.write_string(" with is_eof(" + eof_self + ") {\n")
  if eof_variants.length() == 0 {
    b.write_string("  false\n")
  } else {
    b.write_string("  match self {\n")
    for v in eof_variants {
      let pat = pattern_for(v, false)
      b.write_string("    " + pat + " => true\n")
    }
    b.write_string("    _ => false\n")
    b.write_string("  }\n")
  }
  b.write_string("}\n\n")

  // ToRawKind
  b.write_string("///|\n")
  b.write_string("/// Maps tokens to the same raw-kind space as SyntaxKind.\n")
  b.write_string("pub impl @seam.ToRawKind for " + token_enum.name)
  b.write_string(" with to_raw(self) {\n")
  b.write_string("  let n : Int32 = match self {\n")
  for v in annotated {
    let pat = pattern_for(v, false)
    let kind_name = derive_kind_name(v.name, v.role, v.kind_override)
    let raw = kind_name_to_raw(token_kinds, kind_name)
    b.write_string("    " + pat + " => " + raw.to_string() + "\n")
  }
  b.write_string("  }\n")
  b.write_string("  @seam.RawKind(n)\n")
  b.write_string("}\n")

  // @loom.TokenKinds (emitted when both Eof and ErrorToken variants exist)
  let error_variants = annotated.filter(fn(v) { v.role is ErrorToken })
  if eof_variants.length() > 0 && error_variants.length() > 0 {
    let eof_expr = eof_variants[0].name
    let err_v = error_variants[0]
    let err_expr = if err_v.arg_count == 0 {
      err_v.name
    } else {
      err_v.name + "(\"\")"
    }
    b.write_string("\n///|\n")
    b.write_string(
      "pub impl @loom.TokenKinds for " + token_enum.name + " with eof() {\n",
    )
    b.write_string("  " + eof_expr + "\n")
    b.write_string("}\n\n")
    b.write_string("///|\n")
    b.write_string(
      "pub impl @loom.TokenKinds for " + token_enum.name + " with error() {\n",
    )
    b.write_string("  " + err_expr + "\n")
    b.write_string("}\n\n")
    let trivia_exprs : Array[String] = []
    for tv in trivia_variants {
      if tv.arg_count == 0 {
        trivia_exprs.push(tv.name)
      } else {
        trivia_exprs.push(tv.name + "(\"\")")
      }
    }
    b.write_string("///|\n")
    b.write_string(
      "pub impl @loom.TokenKinds for " + token_enum.name + " with trivia() {\n",
    )
    b.write_string("  [" + trivia_exprs.join(", ") + "]\n")
    b.write_string("}\n")
  }

  b.write_string("\n///|\n")
  b.write_string("pub extend " + token_enum.name + " with @dowdiness/seam.IsEof::{is_eof}\n\n")
  b.write_string("///|\n")
  b.write_string("pub extend " + token_enum.name + " with @dowdiness/seam.IsTrivia::{is_trivia}\n\n")
  b.write_string("///|\n")
  b.write_string("pub extend " + token_enum.name + " with @dowdiness/seam.ToRawKind::{to_raw}\n\n")
  b.write_string("///|\n")
  b.write_string("pub extend " + token_enum.name + " with Show::{output, to_string}\n")

  b.to_string()
}
