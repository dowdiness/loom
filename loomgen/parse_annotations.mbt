///|
/// Parse `#loom.*` annotations from annotated MoonBit enums into validated
/// declarations. Only annotations consumed by active emitters are accepted;
/// unknown or contradictory annotations are rejected at parse time.

///|
enum ViewCardinality {
  ViewOne
  ViewOptional
  ViewZeroOrMore
  ViewOneOrMore
}

///|
/// Role classification for annotated enum variants (token roles and term roles).
enum SyntaxRole {
  // Token roles
  Keyword(String)
  Punct(String)
  Ident
  Literal
  Trivia
  Delimiter
  ErrorToken
  Eof
  // Term (CST node) roles
  Leaf
  Node
  ErrorNode
  Root
  View(String, String, ViewCardinality)
}

///|
struct VariantDecl {
  name : String
  role : SyntaxRole
  arg_count : Int32
  single_string_arg : Bool
  kind_override : String?
  display : String?
  tag_name : String?
  is_void : Bool
  is_rawtext : Bool
  is_sync : Bool
}

///|
struct NamedTokenSet {
  name : String
  variants : Array[String]
}

///|
struct EnumDecl {
  name : String
  variants : Array[VariantDecl]
  token_sets : Array[NamedTokenSet]
}

///|
struct AnnotatedEnums {
  token_enum : EnumDecl?
  term_enum : EnumDecl?
}

///|
let nullary_role_map : Map[String, SyntaxRole] = Map([
  ("ident", Ident),
  ("trivia", Trivia),
  ("delimiter", Delimiter),
  ("error", ErrorToken),
  ("eof", Eof),
  ("leaf", Leaf),
  ("node", Node),
  ("errornode", ErrorNode),
  ("root", Root),
])

///|
fn is_token_role(role : SyntaxRole) -> Bool {
  match role {
    Keyword(_)
    | Punct(_)
    | Ident
    | Literal
    | Trivia
    | Delimiter
    | ErrorToken
    | Eof => true
    Leaf | Node | ErrorNode | Root | View(_, _, _) => false
  }
}

///|
fn is_single_string_arg(args : @list.List[@syntax.ConstrParam]?) -> Bool {
  match args {
    Some(params) if params.length() == 1 =>
      match params.head() {
        Some(p) if p.label is None =>
          match p.ty {
            @syntax.Name(constr_id~, tys~, ..) if tys.is_empty() =>
              match constr_id.id {
                @syntax.Ident(name="String") => true
                _ => false
              }
            _ => false
          }
        _ => false
      }
    _ => false
  }
}

///|
fn parse_annotations(source : String) -> Result[AnnotatedEnums, String] {
  let normalized = normalize_anno_lines(source)
  let (impls, diagnostics) = @parser.parse_string(normalized)
  if diagnostics.length() > 0 {
    let msgs = diagnostics.map(fn(r) { Show::to_string(r.loc) + ": " + r.msg })
    return Err(msgs.join("; "))
  }
  let mut token_enum : EnumDecl? = None
  let mut term_enum : EnumDecl? = None
  for toplevel in impls {
    match toplevel {
      @syntax.TopTypeDef(td) => {
        let is_token = has_loom_attr("token", td.attrs)
        let is_term = has_loom_attr("term", td.attrs)
        if (
            has_loom_attr("token_set", td.attrs) ||
            has_raw_loom_attr("token_set", td.attrs)
          ) &&
          !is_token {
          return Err("#loom.token_set is only valid on #loom.token enums")
        }
        if !is_token && !is_term {
          continue
        }
        if is_token && is_term {
          return Err(
            "enum " + td.tycon + " has both #loom.token and #loom.term",
          )
        }
        let variants = match parse_variants(td.components, is_token) {
          Ok(vs) => vs
          Err(msg) => return Err(msg)
        }
        if is_token {
          if token_enum is Some(_) {
            return Err("multiple #loom.token enums found")
          }
          match validate_token_enum(variants) {
            Err(msg) => return Err(msg)
            Ok(_) => ()
          }
          let token_sets = match extract_token_sets(td.attrs, variants) {
            Ok(sets) => sets
            Err(msg) => return Err(msg)
          }
          token_enum = Some({ name: td.tycon, variants, token_sets, })
        } else {
          if term_enum is Some(_) {
            return Err("multiple #loom.term enums found")
          }
          match validate_term_enum(variants) {
            Err(msg) => return Err(msg)
            Ok(_) => ()
          }
          term_enum = Some({ name: td.tycon, variants, token_sets: [], })
        }
      }
      _ => ()
    }
  }
  Ok({ token_enum, term_enum, })
}

///|
fn parse_variants(
  comp : @syntax.TypeDesc,
  is_token : Bool,
) -> Result[Array[VariantDecl], String] {
  let constrs = match comp {
    @syntax.Variant(cs) | @syntax.ExtensibleEnum(Some(cs)) => cs
    _ => return Ok([])
  }
  let out : Array[VariantDecl] = []
  for cd in constrs {
    let vname = cd.name.name
    let arg_count = match cd.args {
      Some(args) => args.length()
      None => 0
    }
    let single_string_arg = is_single_string_arg(cd.args)
    let mut assigned_role : SyntaxRole? = None
    let mut kind_override : String? = None
    let mut display : String? = None
    let mut tag_name : String? = None
    let mut is_void = false
    let mut is_rawtext = false
    let mut is_sync = false

    for attr in cd.attrs {
      let matched = match attr.parsed {
        Some(@attribute.Apply(id, _)) => id
        Some(@attribute.Ident(id)) => id
        _ => {
          if attr.raw.has_prefix("#loom.") {
            let paren_pos = attr.raw.find("(")
            let end = match paren_pos {
              Some(p) => p
              None => attr.raw.length()
            }
            let ann_name = attr.raw[6:end].to_owned()
            return Err(
              "invalid arguments for #loom." + ann_name + " on " + vname,
            )
          }
          continue
        }
      }
      if matched.qual != Some("loom") {
        continue
      }
      let candidate : SyntaxRole? = match matched.name {
        "keyword" => {
          if count_apply_args(attr.parsed) != 1 {
            return Err(
              "#loom.keyword on " + vname + " requires exactly 1 argument",
            )
          }
          match first_string_from_apply(attr.parsed) {
            Some(s) => Some(Keyword(s))
            None =>
              return Err(
                "#loom.keyword on " + vname + " requires a string argument",
              )
          }
        }
        "punct" => {
          if count_apply_args(attr.parsed) != 1 {
            return Err(
              "#loom.punct on " + vname + " requires exactly 1 argument",
            )
          }
          match first_string_from_apply(attr.parsed) {
            Some(s) => Some(Punct(s))
            None =>
              return Err(
                "#loom.punct on " + vname + " requires a string argument",
              )
          }
        }
        "literal" => {
          let n = count_apply_args(attr.parsed)
          if n > 1 {
            return Err(
              "#loom.literal on " + vname + " accepts at most 1 argument",
            )
          }
          if n == 1 {
            match first_string_from_apply(attr.parsed) {
              Some(override_name) => kind_override = Some(override_name)
              None =>
                return Err(
                  "#loom.literal on " +
                  vname +
                  " argument must be a string literal",
                )
            }
          }
          Some(Literal)
        }
        "display" => {
          if !is_token {
            return Err(
              "#loom.display on term variant " +
              vname +
              " is only valid on token variants",
            )
          }
          if count_apply_args(attr.parsed) != 1 {
            return Err(
              "#loom.display on " + vname + " requires exactly 1 argument",
            )
          }
          match first_string_from_apply(attr.parsed) {
            Some(s) => display = Some(s)
            None =>
              return Err(
                "#loom.display on " +
                vname +
                " argument must be a string literal",
              )
          }
          None
        }
        "view" => {
          let n = count_apply_args(attr.parsed)
          if n < 2 {
            return Err(
              "#loom.view on " +
              vname +
              " requires at least 2 string arguments (target, property)",
            )
          }
          if n > 3 {
            return Err(
              "#loom.view on " +
              vname +
              " accepts at most 3 arguments (target, property, cardinality)",
            )
          }
          let target_node = match nth_string_from_apply(attr.parsed, 0) {
            Some(s) => s
            None =>
              return Err(
                "#loom.view on " +
                vname +
                " first argument must be a string literal (target node)",
              )
          }
          let property_name = match nth_string_from_apply(attr.parsed, 1) {
            Some(s) => s
            None =>
              return Err(
                "#loom.view on " +
                vname +
                " second argument must be a string literal (property name)",
              )
          }
          if !is_valid_mbt_ident(property_name) {
            return Err(
              "#loom.view on " +
              vname +
              " property name \"" +
              property_name +
              "\" is not a valid MoonBit identifier",
            )
          }
          let cardinality = if n == 3 {
            match nth_string_from_apply(attr.parsed, 2) {
              Some("optional") => ViewOptional
              Some("zero_or_more") => ViewZeroOrMore
              Some("one_or_more") => ViewOneOrMore
              Some("one") => ViewOne
              Some(_) =>
                return Err(
                  "#loom.view on " +
                  vname +
                  " third argument must be \"optional\", \"zero_or_more\", \"one_or_more\", or \"one\"",
                )
              None =>
                return Err(
                  "#loom.view on " +
                  vname +
                  " third argument must be a string literal",
                )
            }
          } else {
            ViewOne
          }
          Some(View(target_node, property_name, cardinality))
        }
        "void" => {
          if is_token {
            return Err(
              "token variant " + vname + " cannot have #loom.void annotation",
            )
          }
          if count_apply_args(attr.parsed) > 0 {
            return Err("#loom.void on " + vname + " does not accept arguments")
          }
          is_void = true
          None
        }
        "rawtext" => {
          if is_token {
            return Err(
              "token variant " + vname + " cannot have #loom.rawtext annotation",
            )
          }
          if count_apply_args(attr.parsed) > 0 {
            return Err(
              "#loom.rawtext on " + vname + " does not accept arguments",
            )
          }
          is_rawtext = true
          None
        }
        "tag" => {
          if is_token {
            return Err(
              "token variant " + vname + " cannot have #loom.tag annotation",
            )
          }
          if count_apply_args(attr.parsed) != 1 {
            return Err(
              "#loom.tag on " + vname + " requires exactly 1 string argument",
            )
          }
          match first_string_from_apply(attr.parsed) {
            Some(raw) =>
              match canonical_tag_name(raw) {
                Ok(tag) => tag_name = Some(tag)
                Err(reason) =>
                  return Err("#loom.tag on " + vname + ": " + reason)
              }
            None =>
              return Err(
                "#loom.tag on " + vname + " requires exactly 1 string argument",
              )
          }
          None
        }
        "recovery" => {
          if !is_token {
            return Err(
              "term variant " +
              vname +
              " cannot have #loom.recovery annotation (#loom.recovery is only valid on #loom.token variants)",
            )
          }
          if count_apply_args(attr.parsed) != 1 {
            return Err(
              "#loom.recovery on " +
              vname +
              " requires exactly 1 string argument (e.g. #loom.recovery(\"sync\"))",
            )
          }
          match first_string_from_apply(attr.parsed) {
            Some("sync") => is_sync = true
            Some(mode) =>
              return Err(
                "#loom.recovery on " +
                vname +
                " only supports mode \"sync\", got \"" +
                mode +
                "\"",
              )
            None =>
              return Err(
                "#loom.recovery on " +
                vname +
                " argument must be a string literal",
              )
          }
          None
        }
        _ =>
          match nullary_role_map.get(matched.name) {
            Some(role) => {
              if count_apply_args(attr.parsed) > 0 {
                return Err(
                  "#loom." +
                  matched.name +
                  " on " +
                  vname +
                  " does not accept arguments",
                )
              }
              Some(role)
            }
            None =>
              return Err(
                "unknown #loom." + matched.name + " annotation on " + vname,
              )
          }
      }
      match candidate {
        Some(role) => {
          if assigned_role is Some(_) {
            return Err(
              "variant " + vname + " has conflicting #loom.* annotations",
            )
          }
          assigned_role = Some(role)
        }
        None => ()
      }
    }

    let role = match assigned_role {
      Some(r) => r
      None => {
        let kind = if is_token { "token" } else { "term" }
        return Err(
          "variant " +
          vname +
          " in #loom." +
          kind +
          " enum is missing a #loom.* role annotation",
        )
      }
    }
    if is_token_role(role) != is_token {
      let kind = if is_token { "token" } else { "term" }
      return Err(
        "variant " +
        vname +
        " has role incompatible with #loom." +
        kind +
        " enum",
      )
    }
    if is_void && is_rawtext {
      return Err(
        "variant " +
        vname +
        " has both #loom.void and #loom.rawtext; at most one allowed",
      )
    }
    out.push({
      name: vname,
      role,
      arg_count,
      single_string_arg,
      kind_override,
      display,
      tag_name,
      is_void,
      is_rawtext,
      is_sync,
    })
  }
  Ok(out)
}

///|
fn validate_token_enum(variants : Array[VariantDecl]) -> Result[Unit, String] {
  for v in variants {
    match v.role {
      Eof if v.arg_count > 0 =>
        return Err(
          "#loom.eof variant " + v.name + " must not have constructor arguments",
        )
      ErrorToken if v.arg_count > 0 && !v.single_string_arg =>
        return Err(
          "#loom.error variant " +
          v.name +
          " must have either 0 arguments or a single String payload",
        )
      _ => ()
    }
  }
  Ok(())
}

///|
fn validate_term_enum(variants : Array[VariantDecl]) -> Result[Unit, String] {
  let mut root_count = 0
  let mut error_count = 0
  let seen_tags : Map[String, String] = Map([])
  let variant_roles : Map[String, SyntaxRole] = Map([])
  for v in variants {
    variant_roles.set(v.name, v.role)
    match v.role {
      Root => root_count = root_count + 1
      ErrorNode => error_count = error_count + 1
      _ => ()
    }
    match v.tag_name {
      Some(tag) =>
        match seen_tags.get(tag) {
          Some(prev) =>
            return Err(
              "duplicate #loom.tag \"" +
              tag +
              "\" on " +
              prev +
              " and " +
              v.name,
            )
          None => seen_tags.set(tag, v.name)
        }
      None => ()
    }
  }
  if root_count > 1 {
    return Err(
      "#loom.term enum has multiple #loom.root variants; at most one allowed",
    )
  }
  if error_count > 1 {
    return Err(
      "#loom.term enum has multiple #loom.errornode variants; at most one allowed",
    )
  }
  let view_targets : Map[(String, String), Bool] = Map([])
  for v in variants {
    match v.role {
      View(target, property, _) => {
        match variant_roles.get(target) {
          None =>
            return Err(
              "#loom.view on " +
              v.name +
              " targets unknown variant \"" +
              target +
              "\"",
            )
          Some(Node | Root) => ()
          Some(_) =>
            return Err(
              "#loom.view on " +
              v.name +
              " targets \"" +
              target +
              "\" which is not a node/root variant",
            )
        }
        let pair = (target, property)
        if view_targets.contains(pair) {
          return Err(
            "#loom.view on " +
            v.name +
            " has duplicate (target, property) pair (\"" +
            target +
            "\", \"" +
            property +
            "\")",
          )
        }
        view_targets.set(pair, true)
      }
      _ => ()
    }
  }
  Ok(())
}

///|
/// Split a single `#`-prefixed line containing multiple annotations onto
/// separate lines in one pass, ignoring `#` inside string literals or `//`
/// line comments.
fn split_anno_line(out : StringBuilder, line : StringView) -> Unit {
  if !line.trim().has_prefix("#") {
    out.write_stringview(line)
    return
  }
  guard line.find("#") is Some(first_hash) else {
    out.write_stringview(line)
    return
  }
  let indent = line[:first_hash]
  let len = line.length()
  let mut seg_start = first_hash
  let mut in_string = false
  let mut i = first_hash + 1
  while i < len {
    let c = line.code_unit_at(i).to_int()
    if in_string {
      if c == 0x5C && i + 1 < len {
        i += 2
        continue
      }
      if c == 0x22 {
        in_string = false
      }
      i += 1
    } else if c == 0x22 {
      in_string = true
      i += 1
    } else if c == 0x2F &&
      i + 1 < len &&
      line.code_unit_at(i + 1).to_int() == 0x2F {
      break
    } else if c == 0x23 {
      out.write_stringview(indent)
      out.write_stringview(line[seg_start:i].trim())
      out.write_char('\n')
      seg_start = i
      i += 1
    } else {
      i += 1
    }
  }
  out.write_stringview(indent)
  out.write_stringview(line[seg_start:])
}

///|
/// Prepass: split lines with multiple `#`-delimited annotations onto separate
/// lines so the MoonBit parser preserves each `#loom.*` attribute.
fn normalize_anno_lines(source : String) -> String {
  let out = StringBuilder(capacity=source.length())
  let mut first = true
  for line in source.split("\n") {
    if !first {
      out.write_char('\n')
    }
    first = false
    split_anno_line(out, line)
  }
  out.to_string()
}

///|
fn has_loom_attr(
  name : String,
  attrs : @list.List[@attribute.Attribute],
) -> Bool {
  for attr in attrs {
    match attr.parsed {
      Some(@attribute.Ident(id) | @attribute.Apply(id, _)) =>
        if id.qual == Some("loom") && id.name == name {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn has_raw_loom_attr(
  name : String,
  attrs : @list.List[@attribute.Attribute],
) -> Bool {
  let prefix = "#loom." + name
  for attr in attrs {
    if attr.raw == prefix ||
      attr.raw.has_prefix(prefix + "(") ||
      attr.raw.has_prefix(prefix + " ") {
      return true
    }
  }
  false
}

///|
/// Collect enum-level named token sets and validate all referenced variants.
fn extract_token_sets(
  attrs : @list.List[@attribute.Attribute],
  variants : Array[VariantDecl],
) -> Result[Array[NamedTokenSet], String] {
  let sets : Array[NamedTokenSet] = []
  for attr in attrs {
    match attr.parsed {
      Some(@attribute.Apply(id, props)) if id.qual == Some("loom") &&
        id.name == "token_set" => {
        if props.length() < 2 {
          return Err("#loom.token_set requires a name and at least one variant")
        }
        let name = match props.nth(0) {
          Some(@attribute.Expr(@attribute.Ident(arg))) if arg.qual is None =>
            arg.name
          _ => return Err("#loom.token_set name must be an identifier")
        }
        if !is_valid_mbt_ident(name) {
          return Err("#loom.token_set name must be a valid MoonBit identifier")
        }
        if name == "sync_point" {
          return Err(
            "#loom.token_set sync_point generates reserved function is_sync_point",
          )
        }
        if sets.any(set => set.name == name) {
          return Err("duplicate #loom.token_set declaration: " + name)
        }
        let member_names : Array[String] = []
        for i in 1..<props.length() {
          match props.nth(i) {
            Some(@attribute.Expr(@attribute.Ident(arg))) if arg.qual is None =>
              if member_names.contains(arg.name) {
                return Err(
                  "#loom.token_set " +
                  name +
                  " lists variant " +
                  arg.name +
                  " more than once",
                )
              } else {
                member_names.push(arg.name)
              }
            _ => return Err("#loom.token_set members must be identifiers")
          }
        }
        for variant_name in member_names {
          if !variants.any(variant => variant.name == variant_name) {
            return Err(
              "unknown token variant " +
              variant_name +
              " in #loom.token_set " +
              name,
            )
          }
        }
        sets.push({ name, variants: member_names, })
      }
      Some(@attribute.Ident(id)) if id.qual == Some("loom") &&
        id.name == "token_set" =>
        return Err("#loom.token_set requires a name and at least one variant")
      _ =>
        if attr.raw.has_prefix("#loom.token_set") {
          return Err("#loom.token_set arguments must be identifiers")
        }
    }
  }
  Ok(sets)
}

///|
fn first_string_from_apply(parsed : @attribute.Expr?) -> String? {
  match parsed {
    Some(@attribute.Apply(_, props)) =>
      match props.head() {
        Some(@attribute.Expr(@attribute.String(lit))) => Some(lit.to_string())
        _ => None
      }
    _ => None
  }
}

///|
fn nth_string_from_apply(parsed : @attribute.Expr?, index : Int32) -> String? {
  match parsed {
    Some(@attribute.Apply(_, props)) =>
      match props.nth(index) {
        Some(@attribute.Expr(@attribute.String(lit))) => Some(lit.to_string())
        _ => None
      }
    _ => None
  }
}

///|
fn count_apply_args(parsed : @attribute.Expr?) -> Int32 {
  match parsed {
    Some(@attribute.Apply(_, props)) => props.length()
    _ => 0
  }
}

///|
fn canonical_tag_name(raw : String) -> Result[String, String] {
  if raw.length() == 0 {
    return Err("tag name must not be empty")
  }
  let out = StringBuilder()
  for i = 0; i < raw.length(); i = i + 1 {
    let c = raw.code_unit_at(i).to_int()
    let lower = if c >= 65 && c <= 90 { c + 32 } else { c }
    let valid = (lower >= 97 && lower <= 122) ||
      (lower >= 48 && lower <= 57) ||
      lower == 45 ||
      lower == 58
    if !valid || (i == 0 && (lower < 97 || lower > 122)) {
      return Err("invalid tag name: " + raw)
    }
    out.write_char(lower.to_char().unwrap())
  }
  Ok(out.to_string())
}
