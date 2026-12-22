///|
/// Persistent append-only RawKind registry derived from the Fork architecture decision.
/// Tracks tombstoned raws so retired kind numbers are never reused.
struct RawKindRegistry {
  known : Map[String, Int32]
  mut next_raw : Int32
  tombstones : @hashset.HashSet[Int32]
}

///|
fn RawKindRegistry::RawKindRegistry() -> Self {
  { known: Map([]), next_raw: 0, tombstones: @hashset.HashSet([]), }
}

///|
fn RawKindRegistry::assign(self : Self, name : String) -> Int32 {
  match self.known.get(name) {
    Some(raw) => raw
    None => {
      let raw = self.next_raw
      self.known.set(name, raw)
      self.next_raw = raw + 1
      raw
    }
  }
}

///|
fn RawKindRegistry::reserve(self : Self, name : String, raw : Int32) -> Unit {
  match self.known.get(name) {
    Some(existing) if existing == raw => ()
    Some(_) => abort("raw conflict for name: " + name)
    None => {
      // Also check tombstones and existing known raws
      if self.tombstones.contains(raw) {
        abort("raw " + raw.to_string() + " is tombstoned")
      }
      for pair in self.known {
        let (_n, r) = pair
        if r == raw {
          abort("raw " + raw.to_string() + " already used")
        }
      }
      self.known.set(name, raw)
      if raw >= self.next_raw {
        self.next_raw = raw + 1
      }
    }
  }
}

///|
fn RawKindRegistry::seed(self : Self, entries : Array[(String, Int32)]) -> Unit {
  for pair in entries {
    let (name, raw) = pair
    self.reserve(name, raw)
  }
}

///|
/// Seed tombstoned raws so they block future reuse across regeneration cycles.
/// `rawns`: raw numbers to take from prior generated output.
fn RawKindRegistry::seed_retired(self : Self, rawns : Array[Int32]) -> Unit {
  for raw in rawns {
    // Sanity-check: a tombstoned raw must not be in the active set.
    for pair in self.known {
      let (_n, r) = pair
      if r == raw {
        abort("seed_retired: raw " + raw.to_string() + " is still active")
      }
    }
    self.tombstones.insert(raw)
    if raw >= self.next_raw {
      self.next_raw = raw + 1
    }
  }
}

///|
/// Return the set of tombstoned raws as a sorted array (copy, not live reference).
fn RawKindRegistry::tombstoned_rawns(self : Self) -> Array[Int32] {
  let raws = self.tombstones.to_array()
  raws.sort()
  raws
}

///|
fn is_seam_pkg(pkg : String) -> Bool {
  pkg == "seam" || pkg.has_suffix("/seam")
}

///|
fn is_to_raw_kind_trait(trait_ : @syntax.TypeName) -> Bool {
  match trait_.name {
    @syntax.Dot(pkg~, id="ToRawKind") => is_seam_pkg(pkg)
    @syntax.Ident(name="ToRawKind") => true
    _ => false
  }
}

///|
fn is_syntax_kind_type(ty : @syntax.Type) -> Bool {
  match ty {
    @syntax.Name(constr_id~, tys~, ..) if tys.is_empty() =>
      match constr_id.id {
        @syntax.Ident(name="SyntaxKind") => true
        _ => false
      }
    _ => false
  }
}

///|
fn first_param_name(params : @list.List[@syntax.Parameter]) -> String? {
  match params.head() {
    Some(@syntax.Parameter::Positional(binder~, ..)) => Some(binder.name)
    _ => None
  }
}

///|
fn is_ident_expr(expr : @syntax.Expr, name : String) -> Bool {
  match expr {
    @syntax.Expr::Group(expr=inner, ..) => is_ident_expr(inner, name)
    @syntax.Expr::Ident(id~, ..) =>
      match id.name {
        @syntax.Ident(name=ident_name) => ident_name == name
        _ => false
      }
    _ => false
  }
}

///|
fn is_raw_kind_constr(constr : @syntax.Constructor) -> Bool {
  if constr.name.name != "RawKind" {
    return false
  }
  match constr.extra_info {
    @syntax.NoExtraInfo => true
    @syntax.Package(pkg) => is_seam_pkg(pkg)
    _ => false
  }
}

///|
fn extract_syntax_kind_pat_name(pat : @syntax.Pattern) -> String? {
  match pat {
    @syntax.Pattern::Constr(constr~, args=None, ..) =>
      match constr.extra_info {
        @syntax.NoExtraInfo => Some(constr.name.name)
        @syntax.TypeName(tn) =>
          match tn.name {
            @syntax.Ident(name="SyntaxKind") => Some(constr.name.name)
            _ => None
          }
        _ => None
      }
    _ => None
  }
}

///|
fn extract_int_literal(expr : @syntax.Expr) -> Int32? {
  match expr {
    @syntax.Expr::Group(expr=inner, ..) => extract_int_literal(inner)
    @syntax.Expr::Constant(c=@syntax.Constant::Int(lit), ..) =>
      if is_all_digits(lit) {
        Some(parse_int(lit))
      } else {
        None
      }
    _ => None
  }
}

///|
fn extract_raw_value(expr : @syntax.Expr) -> Int32? {
  match expr {
    @syntax.Expr::Group(expr=inner, ..) => extract_raw_value(inner)
    @syntax.Expr::Constant(..) => extract_int_literal(expr)
    @syntax.Expr::Apply(func=@syntax.Expr::Constr(constr~, ..), args~, ..) =>
      if is_raw_kind_constr(constr) && args.length() == 1 {
        match args.head() {
          Some(arg) if arg.kind is @syntax.Positional =>
            extract_int_literal(arg.value)
          _ => None
        }
      } else {
        None
      }
    _ => None
  }
}

///|
fn collect_match_raw_pairs(
  expr : @syntax.Expr,
  param_name : String,
  pairs : Array[(String, Int32)],
) -> Unit {
  match expr {
    @syntax.Expr::Match(expr=scrutinee, cases~, ..) if is_ident_expr(
        scrutinee, param_name,
      ) =>
      for c in cases {
        if c.guard_ is Some(_) {
          continue
        }
        match
          (extract_syntax_kind_pat_name(c.pattern), extract_raw_value(c.body)) {
          (Some(name), Some(raw)) => pairs.push((name, raw))
          _ => ()
        }
      }
    @syntax.Expr::Let(expr=rhs, body~, ..) => {
      collect_match_raw_pairs(rhs, param_name, pairs)
      collect_match_raw_pairs(body, param_name, pairs)
    }
    @syntax.Expr::Sequence(exprs~, last_expr~, ..) => {
      for e in exprs {
        collect_match_raw_pairs(e, param_name, pairs)
      }
      collect_match_raw_pairs(last_expr, param_name, pairs)
    }
    @syntax.Expr::Group(expr=inner, ..) =>
      collect_match_raw_pairs(inner, param_name, pairs)
    _ => ()
  }
}

///|
/// Extract (kind_name, raw) pairs from an existing syntax_kind.mbt file.
/// Parses the source with `moonbitlang/parser` and walks the `to_raw` body
/// of the `@seam.ToRawKind` implementation for `SyntaxKind`.
fn extract_raw_pairs(source : String) -> Array[(String, Int32)] {
  let pairs : Array[(String, Int32)] = []
  let (impls, _diagnostics) = @parser.parse_string(source)
  for toplevel in impls {
    match toplevel {
      @syntax.TopImpl(
        self_ty=Some(self_ty),
        trait_~,
        method_name~,
        params~,
        body=@syntax.DeclBody(expr~),
        ..
      ) if is_to_raw_kind_trait(trait_) &&
        is_syntax_kind_type(self_ty) &&
        method_name.name == "to_raw" =>
        match first_param_name(params) {
          Some(param_name) => collect_match_raw_pairs(expr, param_name, pairs)
          None => ()
        }
      _ => ()
    }
  }
  pairs
}

///|
/// Parse tombstoned raw numbers from a previously-generated syntax_kind.mbt (or .g.mbt).
fn extract_retired_rawns(source : String) -> Array[Int32] {
  let raws : Array[Int32] = []
  let lines = source.split("\n").to_array()
  for line in lines {
    let trimmed = line.trim().to_owned()
    let prefix = "// #loom.retired: "
    if trimmed.has_prefix(prefix) {
      let suffix = trimmed[prefix.length():].trim().to_owned()
      for part in suffix.split(",").to_array() {
        let raw_str = part.trim().to_owned()
        if is_all_digits(raw_str) {
          raws.push(parse_int(raw_str))
        }
      }
    }
  }
  raws
}

///|
fn parse_int(s : String) -> Int32 {
  for i = 0, n = 0; i < s.length(); {
    let c = s[i]
    if c >= '0' && c <= '9' {
      continue i + 1, n * 10 + (c.to_int() - '0'.to_int())
    }
    continue i + 1, n
  } nobreak {
    n
  }
}

///|
fn is_all_digits(s : String) -> Bool {
  if s.length() == 0 {
    return false
  }
  for i in 0..<s.length() {
    if s[i] < '0' || s[i] > '9' {
      return false
    }
  }
  true
}
