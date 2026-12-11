///|
/// loomgen: code generator for MoonBit 1.0 loom/seam languages.
/// Usage: loomgen [--seed <syntax_kind.mbt>] [--term <term.mbt>] [--skip-syntax] <token.mbt> [token_out_dir] [syntax_out_dir]
///
/// Reads annotated MoonBit source and emits:
///   - token_impls.g.mbt       (Show, @seam.*, @loom.TokenKinds)
///   - sync_point.g.mbt        (is_sync_point from #loom.recovery("sync"))
///   - token_membership.g.mbt  (is_<set> from #loom.token_set)
///   - syntax_kind.mbt         (SyntaxKind, @seam.*, @loom.SyntaxKinds)
///   - element_props.g.mbt     (is_void_element / is_raw_text_element)
///   - views.g.mbt             (typed CST view accessors from #loom.view)

///|
fn first_value(arr : Array[String]) -> String? {
  if arr.length() > 0 {
    Some(arr[0])
  } else {
    None
  }
}

///|
/// Lexically normalize a directory path for comparisons.
fn normalize_dir(s : String) -> String {
  let absolute = s.length() > 0 && s[0] == '/'
  let mut segments : Array[String] = []
  for segment in s.split("/") {
    if segment == "" || segment == "." {
      continue
    }
    if segment == ".." {
      if segments.length() > 0 && segments[segments.length() - 1] != ".." {
        segments = segments[:segments.length() - 1].to_owned()
      } else if !absolute {
        segments.push("..")
      }
    } else {
      segments.push(segment.to_owned())
    }
  }
  let joined = segments.join("/")
  if absolute {
    if joined.length() == 0 {
      "/"
    } else {
      "/" + joined
    }
  } else if joined.length() == 0 {
    "."
  } else {
    joined
  }
}

///|
/// Reject named token-set functions that would collide with other generated
/// top-level helpers in a shared output package.
fn token_set_output_conflict(
  token_enum : EnumDecl,
  term_enum : EnumDecl?,
  token_out : String,
  syntax_out : String,
  skip_syntax : Bool,
) -> String? {
  let same_token_syntax = normalize_dir(token_out) == normalize_dir(syntax_out)
  let has_void = match term_enum {
    Some(term) => term.variants.any(v => v.is_void)
    None => false
  }
  let has_rawtext = match term_enum {
    Some(term) => term.variants.any(v => v.is_rawtext)
    None => false
  }
  for token_set in token_enum.token_sets {
    let generated_name = "is_" + token_set.name
    if !skip_syntax &&
      same_token_syntax &&
      generated_name == "is_void_element" &&
      has_void {
      return Some(token_set.name + " conflicts with generated is_void_element")
    }
    if !skip_syntax &&
      same_token_syntax &&
      generated_name == "is_raw_text_element" &&
      has_rawtext {
      return Some(
        token_set.name + " conflicts with generated is_raw_text_element",
      )
    }
  }
  None
}

///|
fn parse_args(argv : Array[String]) -> Result[@argparse.Matches, String] {
  let cmd = @argparse.Command(
    "loomgen",
    about="Generate loom/seam trait impls and helpers from annotated MoonBit enums.",
    flags=[
      @argparse.FlagArg("skip-syntax", about="Skip generating syntax_kind.mbt"),
    ],
    options=[
      @argparse.OptionArg(
        "seed",
        about="Seed raw-kind numbers from existing syntax_kind.mbt",
      ),
      @argparse.OptionArg(
        "term",
        about="Term-annotated source file for #loom.term enum",
      ),
    ],
    positionals=[
      @argparse.PositionArg("source", about="Annotated token enum source file"),
      @argparse.PositionArg(
        "token-out",
        num_args=@argparse.ValueRange(lower=0, upper=1),
        about="Token output directory",
      ),
      @argparse.PositionArg(
        "syntax-out",
        num_args=@argparse.ValueRange(lower=0, upper=1),
        about="Syntax output directory",
      ),
    ],
  )
  let m = cmd.parse(argv~, env=Map([])) catch {
    err => return Err(err.to_string())
  }
  Ok(m)
}

///|
/// Phase 1: Create and seed the raw-kind registry from an existing file (--seed)
/// and auto-restore tombstoned raws from prior output.
fn setup_registry(
  seed_path : String?,
  skip_syntax : Bool,
  token_out : String,
  syntax_out : String,
) -> Result[RawKindRegistry, Unit] {
  let registry = RawKindRegistry::new()

  match seed_path {
    Some(path) => {
      let seed_src = @fs.read_file_to_string(path) catch {
        _ => {
          println("Error reading " + path)
          return Err(())
        }
      }
      let seed_pairs = extract_raw_pairs(seed_src)
      println(
        "Seeded " +
        seed_pairs.length().to_string() +
        " raw kind entries from " +
        path,
      )
      registry.seed(seed_pairs)
    }
    None => {
      let prior_path = syntax_out + "/syntax_kind.mbt"
      if @fs.path_exists(prior_path) {
        let seed_src = @fs.read_file_to_string(prior_path) catch { _ => "" }
        if seed_src.length() > 0 {
          let seed_pairs = extract_raw_pairs(seed_src)
          if seed_pairs.length() > 0 {
            println(
              "Auto-seeded " +
              seed_pairs.length().to_string() +
              " raw kind entries from " +
              prior_path,
            )
            registry.seed(seed_pairs)
          }
        }
      } else {
        println(
          "Note: no --seed flag given and no prior output found in " +
          syntax_out +
          "; raw-kind numbers may differ from previous runs",
        )
      }
    }
  }

  let registry_path = if skip_syntax {
    let companion = token_out + "/loom.registry.g.txt"
    if @fs.path_exists(companion) {
      companion
    } else {
      syntax_out + "/syntax_kind.mbt"
    }
  } else {
    syntax_out + "/syntax_kind.mbt"
  }
  if @fs.path_exists(registry_path) {
    let prev_src = @fs.read_file_to_string(registry_path) catch { _ => "" }
    if prev_src.length() > 0 {
      let retired_raws = extract_retired_rawns(prev_src)
      if retired_raws.length() > 0 {
        registry.seed_retired(retired_raws)
        println(
          "Restored " +
          retired_raws.length().to_string() +
          " tombstoned raws from " +
          registry_path,
        )
      }
    }
  }
  Ok(registry)
}

///|
struct KindBuildResult {
  kinds : Array[(String, Int32)]
  term_kinds : Array[(String, Int32)]
  trivia_set : @hashset.HashSet[String]
  error_set : @hashset.HashSet[String]
  root_node_name : String?
  error_node_name : String?
}

///|
/// Phase 2: Build kind entries from annotated enums, collect trivia/error sets,
/// and validate cross-enum collisions.
fn build_kinds(
  te : EnumDecl,
  registry : RawKindRegistry,
  term_enum_decl : EnumDecl?,
) -> Result[KindBuildResult, String] {
  let kinds = build_kind_entries(te, registry)
  let trivia_set : @hashset.HashSet[String] = @hashset.HashSet([])
  let error_set : @hashset.HashSet[String] = @hashset.HashSet([])
  for v in te.variants {
    match v.role {
      Trivia =>
        trivia_set.insert(derive_kind_name(v.name, Trivia, v.kind_override))
      ErrorToken =>
        error_set.insert(derive_kind_name(v.name, ErrorToken, v.kind_override))
      _ => ()
    }
  }
  let term_kinds = match term_enum_decl {
    Some(term_enum) => build_kind_entries(term_enum, registry)
    None => []
  }
  if term_kinds.length() > 0 {
    let token_names : @hashset.HashSet[String] = @hashset.HashSet([])
    for pair in kinds {
      let (name, _) = pair
      token_names.insert(name)
    }
    for pair in term_kinds {
      let (name, _) = pair
      if token_names.contains(name) {
        return Err(
          "token kind \"" +
          name +
          "\" conflicts with a term kind of the same name\n" +
          "  Both enums define \"" +
          name +
          "\". Rename the term variant or adjust the token annotation.",
        )
      }
    }
  }
  let mut root_node_name : String? = None
  let mut error_node_name : String? = None
  match term_enum_decl {
    Some(term_enum) =>
      for v in term_enum.variants {
        match v.role {
          Root =>
            root_node_name = Some(
              derive_kind_name(v.name, Root, v.kind_override),
            )
          ErrorNode => {
            let name = derive_kind_name(v.name, ErrorNode, v.kind_override)
            error_node_name = Some(name)
            error_set.insert(name)
          }
          _ => ()
        }
      }
    None => ()
  }
  Ok({
    kinds,
    term_kinds,
    trivia_set,
    error_set,
    root_node_name,
    error_node_name,
  })
}

///|
/// Phase 3: Write all output files.
fn write_outputs(
  te : EnumDecl,
  build : KindBuildResult,
  retired_rawns : Array[Int32],
  skip_syntax : Bool,
  token_out : String,
  syntax_out : String,
  term_enum_decl : EnumDecl?,
) -> Result[Unit, Unit] {
  let token_impls_content = emit_token_impls(te, build.kinds)
  @fs.write_string_to_file(
    token_out + "/token_impls.g.mbt",
    token_impls_content,
  ) catch {
    _ => {
      println("Error writing " + token_out + "/token_impls.g.mbt")
      return Err(())
    }
  }
  println("  " + token_out + "/token_impls.g.mbt")

  let token_membership_content = emit_token_membership(te)
  if token_membership_content.length() > 0 {
    @fs.write_string_to_file(
      token_out + "/token_membership.g.mbt",
      token_membership_content,
    ) catch {
      _ => {
        println("Error writing " + token_out + "/token_membership.g.mbt")
        return Err(())
      }
    }
    println("  " + token_out + "/token_membership.g.mbt")
  } else if @fs.path_exists(token_out + "/token_membership.g.mbt") {
    @fs.remove_file(token_out + "/token_membership.g.mbt") catch {
      _ =>
        println(
          "Warning: could not remove stale " +
          token_out +
          "/token_membership.g.mbt",
        )
    }
  }

  let sync_point_content = emit_sync_point(te)
  @fs.write_string_to_file(token_out + "/sync_point.g.mbt", sync_point_content) catch {
    _ => {
      println("Error writing " + token_out + "/sync_point.g.mbt")
      return Err(())
    }
  }
  println("  " + token_out + "/sync_point.g.mbt")

  if !skip_syntax {
    let syntax_kind_content = emit_syntax_kind(
      build.kinds,
      build.term_kinds,
      build.trivia_set,
      build.error_set,
      build.root_node_name,
      build.error_node_name,
      retired_rawns,
    )
    @fs.write_string_to_file(
      syntax_out + "/syntax_kind.mbt",
      syntax_kind_content,
    ) catch {
      _ => {
        println("Error writing " + syntax_out + "/syntax_kind.mbt")
        return Err(())
      }
    }
    println("  " + syntax_out + "/syntax_kind.mbt")

    match term_enum_decl {
      Some(term_enum_val) =>
        match emit_element_props(term_enum_val) {
          Some(content) => {
            @fs.write_string_to_file(
              syntax_out + "/element_props.g.mbt",
              content,
            ) catch {
              _ => {
                println("Error writing " + syntax_out + "/element_props.g.mbt")
                return Err(())
              }
            }
            println("  " + syntax_out + "/element_props.g.mbt")
          }
          None =>
            @fs.remove_file(syntax_out + "/element_props.g.mbt") catch {
              _ => ()
            }
        }
      None =>
        @fs.remove_file(syntax_out + "/element_props.g.mbt") catch {
          _ => ()
        }
    }

    let views_path = syntax_out + "/views.g.mbt"
    let mut views_written = false
    match term_enum_decl {
      Some(term_enum_val) => {
        let content = emit_view_accessors(term_enum_val, "SyntaxKind")
        if content.length() > 0 {
          @fs.write_string_to_file(views_path, content) catch {
            _ => {
              println("Error writing " + views_path)
              return Err(())
            }
          }
          println("  " + views_path)
          views_written = true
        }
      }
      None => ()
    }
    if !views_written && @fs.path_exists(views_path) {
      @fs.remove_file(views_path) catch {
        _ => println("Warning: could not remove stale " + views_path)
      }
    }
  } else {
    let parts = retired_rawns.map(fn(r) { r.to_string() })
    let line = "// #loom.retired: " + parts.join(", ")
    @fs.write_string_to_file(token_out + "/loom.registry.g.txt", line) catch {
      _ => ()
    }
  }

  Ok(())
}

///|
fn read_and_parse(source_path : String) -> Result[AnnotatedEnums, Unit] {
  let src = @fs.read_file_to_string(source_path) catch {
    _ => {
      println("Error reading " + source_path)
      return Err(())
    }
  }
  match parse_annotations(src) {
    Err(msg) => {
      println("Parse error: " + msg)
      Err(())
    }
    Ok(a) => Ok(a)
  }
}

///|
fn load_term_enum(term_path : String) -> Result[AnnotatedEnums, Unit] {
  let term_src = @fs.read_file_to_string(term_path) catch {
    _ => {
      println("Error reading " + term_path)
      return Err(())
    }
  }
  match parse_annotations(term_src) {
    Err(msg) => {
      println("Error parsing term source " + term_path + ": " + msg)
      Err(())
    }
    Ok(a) => {
      if a.token_enum is Some(_) {
        println("--term file should not contain a #loom.token enum")
        return Err(())
      }
      Ok(a)
    }
  }
}

///|
fn main {
  let argv = @env.args()
  let matches = match parse_args(argv[1:].to_owned()) {
    Ok(m) => m
    Err(msg) => {
      println(msg)
      @sys.exit(1)
      return
    }
  }
  let seed_path = first_value(matches.values.get_or_default("seed", []))
  let skip_syntax = matches.flags.get_or_default("skip-syntax", false)
  let term_path = first_value(matches.values.get_or_default("term", []))
  let source_path = match
    first_value(matches.values.get_or_default("source", [])) {
    Some(p) => p
    None => {
      println("error: source file required")
      @sys.exit(1)
      return
    }
  }
  let token_out = first_value(matches.values.get_or_default("token-out", [])).unwrap_or(
    ".",
  )
  let syntax_out = first_value(matches.values.get_or_default("syntax-out", [])).unwrap_or(
    token_out,
  )

  let annotated = match read_and_parse(source_path) {
    Err(_) => {
      @sys.exit(1)
      return
    }
    Ok(a) => a
  }
  let te = match annotated.token_enum {
    None => {
      println("No #loom.token enum found in " + source_path)
      @sys.exit(1)
      return
    }
    Some(e) => e
  }

  let mut term_enum_decl = annotated.term_enum
  match term_path {
    Some(tp) => {
      let term_annotated = match load_term_enum(tp) {
        Err(_) => {
          @sys.exit(1)
          return
        }
        Ok(a) => a
      }
      if term_enum_decl is Some(_) && term_annotated.term_enum is Some(_) {
        println("Both primary source and --term provide a #loom.term enum")
        @sys.exit(1)
        return
      }
      if term_annotated.term_enum is Some(_) {
        term_enum_decl = term_annotated.term_enum
      }
    }
    None => ()
  }

  match
    token_set_output_conflict(
      te, term_enum_decl, token_out, syntax_out, skip_syntax,
    ) {
    Some(message) => {
      println("error: " + message)
      @sys.exit(1)
      return
    }
    None => ()
  }

  for dir in [token_out, syntax_out] {
    if !@fs.path_exists(dir) {
      @fs.create_dir(dir) catch {
        _ => {
          println("Error creating directory " + dir)
          @sys.exit(1)
          return
        }
      }
    }
  }

  let registry = match
    setup_registry(seed_path, skip_syntax, token_out, syntax_out) {
    Err(_) => {
      @sys.exit(1)
      return
    }
    Ok(r) => r
  }

  let build_result = match build_kinds(te, registry, term_enum_decl) {
    Err(message) => {
      println("error: " + message)
      @sys.exit(1)
      return
    }
    Ok(r) => r
  }

  let retired_rawns = registry.tombstoned_rawns()
  match
    write_outputs(
      te, build_result, retired_rawns, skip_syntax, token_out, syntax_out, term_enum_decl,
    ) {
    Err(_) => {
      @sys.exit(1)
      return
    }
    Ok(_) => ()
  }
}
