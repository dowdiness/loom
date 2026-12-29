///|
/// Session callbacks created by `Language::open_session` with parser state type
/// `S` erased behind closures.
priv struct ParseSession {
  initial : ParseSnapshot
  reparse_incremental : (ParseSnapshot, String, DamageRange) -> ParseSnapshot
  reparse_full : (@diagnostic.SourceId, String, Int32) -> ParseSnapshot
  stage_incremental : (ParseSnapshot, String, DamageRange) -> (
    ParseSnapshot,
    () -> Unit,
  )
}

///|
/// Immutable language definition bundling lexing, parsing, and incremental settings.
struct Language[T, K] {
  policy : @seam.SyntaxPolicy
  parse_isolated : (@diagnostic.SourceId, String) -> (
    @seam.SyntaxNode,
    DiagnosticSet,
  )
  open_session : (@diagnostic.SourceId, String) -> ParseSession
  _marker : (T, K)?
}

///|
/// Return the immutable `SyntaxPolicy` derived from `K::trivia_kinds()`,
/// `K::error_kinds()`, and `K::incomplete()`.
pub fn[T, K] Language::policy(self : Language[T, K]) -> @seam.SyntaxPolicy {
  self.policy
}

///|
/// Create a stateless language definition (`S = Unit, N = Unit`).
pub fn[T, K : SyntaxKinds] Language::Language(
  lexer~ : Lexer[T],
  token_kind~ : (T) -> K,
  parse~ : (SyntaxContext[T, K, Unit, Unit]) -> Unit,
  reuse_threshold? : Int32,
  max_errors? : Int32,
  max_depth? : Int32,
  definitions? : Definitions,
) -> Language[T, K] {
  Language::stateful(
    lexer~,
    token_kind~,
    initial_state=(),
    parse~,
    reuse_threshold?,
    max_errors?,
    max_depth?,
    definitions?,
  )
}

///|
/// Create a language definition whose parser threads an immutable `Eq`
/// inherited context state `S` and optional node-local keys `N`.
///
/// Every CST node records the active `ctx.state()` (and any node-local `key`
/// passed to `SyntaxContext::node` / `recover`) and retains them across edits,
/// so both `S` and `N` must be immutable (never store mutable caches in them).
/// Incremental reuse compares `state` and `node_key` by exact `Eq`. Both `S`
/// and `N` are erased inside `Language[T, K]` so callers (`Parser`,
/// `@loom_reactive.Parser`, and tests) stay independent of them.
///
/// `definitions` lets the parser ask whether a name is defined anywhere in the
/// document (see `Definitions`).
pub fn[T, K : SyntaxKinds, S, N] Language::stateful(
  lexer~ : Lexer[T],
  token_kind~ : (T) -> K,
  initial_state~ : S,
  parse~ : (SyntaxContext[T, K, S, N]) -> Unit,
  reuse_threshold? : Int32,
  max_errors? : Int32,
  max_depth? : Int32,
  definitions? : Definitions,
) -> Language[T, K] {
  let trivia_raw : Array[@seam.RawKind] = []
  for kind in K::trivia_kinds() {
    trivia_raw.push(@seam.ToRawKind::to_raw(kind))
  }
  let error_raw : Array[@seam.RawKind] = [@seam.ToRawKind::to_raw(K::error())]
  for kind in K::error_kinds() {
    error_raw.push(@seam.ToRawKind::to_raw(kind))
  }
  let policy = @seam.SyntaxPolicy(
    trivia_kinds=trivia_raw,
    error_kinds=error_raw,
    incomplete_kind?=K::incomplete().map(@seam.ToRawKind::to_raw),
  )
  let trivia_matcher = trivia_matcher_from_policy(policy)
  let reuse_threshold = reuse_threshold.unwrap_or(16)
  let max_errors = max_errors.unwrap_or(50)
  let token_raw_kind = fn(tok : T) -> @seam.RawKind {
    @seam.ToRawKind::to_raw(token_kind(tok))
  }
  let no_names : Set[String] = Set([])
  let names_of = fn(source : String, tree : () -> @seam.CstNode) {
    match definitions {
      Some(definitions) if (definitions.may_occur)(source) =>
        (definitions.names)(tree())
      _ => no_names
    }
  }
  let collect_names = fn(
    source_id : @diagnostic.SourceId,
    source : String,
    lex : SessionLexResult[T],
  ) -> Set[String] {
    names_of(source, () => {
      let ctx : SyntaxContext[T, K, S, N] = SyntaxContext(
        source_id,
        source,
        lex,
        initial_state,
        max_errors,
        max_depth,
        policy,
        trivia_matcher,
        token_raw_kind,
        collecting=true,
      )
      parse(ctx)
      ctx.finish_once().0.cst_node()
    })
  }
  let parse_isolated = fn(
    source_id : @diagnostic.SourceId,
    source : String,
  ) -> (@seam.SyntaxNode, DiagnosticSet) {
    let lex = (lexer.open_session().lex_full)(source_id, source)
    let ctx : SyntaxContext[T, K, S, N] = SyntaxContext(
      source_id,
      source,
      lex,
      initial_state,
      max_errors,
      max_depth,
      policy,
      trivia_matcher,
      token_raw_kind,
      defined_names=collect_names(source_id, source, lex),
    )
    parse(ctx)
    ctx.finish_once()
  }
  let run_parse = fn(
    source_id : @diagnostic.SourceId,
    source : String,
    revision : Int32,
    owner : Ref[Unit],
    lex : SessionLexResult[T],
    interner : @seam.TokenInterner,
    defined_names : Set[String],
    reuse : ReuseCursor[S, N]?,
  ) -> (ParseSnapshot, ReuseMeta[S, N]) {
    let ctx : SyntaxContext[T, K, S, N] = SyntaxContext(
      source_id,
      source,
      lex,
      initial_state,
      max_errors,
      max_depth,
      policy,
      trivia_matcher,
      token_raw_kind,
      reuse?,
      defined_names~,
    )
    parse(ctx)
    let parsed = ctx.finish_incremental(reuse_threshold, interner)
    (
      {
        source_id,
        source,
        syntax: parsed.syntax,
        diagnostics: parsed.diagnostics,
        reuse_count: parsed.reuse_count,
        revision,
        owner,
      },
      parsed.reuse_meta,
    )
  }
  let run_incremental_parse = fn(
    source_id : @diagnostic.SourceId,
    source : String,
    revision : Int32,
    owner : Ref[Unit],
    lex : SessionLexResult[T],
    interner : @seam.TokenInterner,
    old_names : Set[String],
    reuse : ReuseCursor[S, N],
  ) -> (ParseSnapshot, ReuseMeta[S, N], Set[String]) {
    let (first, first_meta) = run_parse(
      source_id,
      source,
      revision,
      owner,
      lex,
      interner,
      old_names,
      Some(reuse),
    )
    let first_cst = first.syntax.cst_node()
    let names = names_of(source, () => first_cst)
    let changed_names = names.symmetric_difference(old_names)
    if changed_names.is_empty() {
      return (first, first_meta, names)
    }
    let (second, second_meta) = run_parse(
      source_id,
      source,
      revision,
      owner,
      lex,
      interner,
      names,
      Some(
        ReuseCursor(
          first_cst,
          first_meta,
          DamageRange::none(),
          changed_names=changed_names
            .iter()
            .fold(init=NameSet::empty(), (set, name) => {
              set.union(NameSet::of(name))
            }),
        ),
      ),
    )
    // The second parse also reuses nodes that the first one had to parse, so
    // its own count would report reuse even after an edit of everything.
    let reuse_count = first.reuse_count.min(second.reuse_count)
    ({ ..second, reuse_count, }, second_meta, names)
  }
  let open_session = fn(
    source_id : @diagnostic.SourceId,
    source : String,
  ) -> ParseSession {
    let owner : Ref[Unit] = Ref::Ref(())
    let lex_session = lexer.open_session()
    let token_interner = @seam.TokenInterner()
    let parse_full = fn(
      id : @diagnostic.SourceId,
      src : String,
      revision : Int32,
    ) -> (ParseSnapshot, ReuseMeta[S, N], Set[String]) {
      let lex = (lex_session.lex_full)(id, src)
      let names = collect_names(id, src, lex)
      let (snapshot, reuse_meta) = run_parse(
        id,
        src,
        revision,
        owner,
        lex,
        token_interner,
        names,
        None,
      )
      (snapshot, reuse_meta, names)
    }
    let (initial, initial_meta, initial_names) = parse_full(
      source_id, source, 0,
    )
    let mut last_reuse_meta = initial_meta
    let mut last_names = initial_names
    let reparse_full = fn(
      id : @diagnostic.SourceId,
      src : String,
      revision : Int32,
    ) -> ParseSnapshot {
      token_interner.clear()
      let (snapshot, reuse_meta, names) = parse_full(id, src, revision)
      last_reuse_meta = reuse_meta
      last_names = names
      snapshot
    }
    let reparse_incremental = fn(
      prev : ParseSnapshot,
      new_source : String,
      damage : DamageRange,
    ) -> ParseSnapshot {
      let (lex, eff_damage) = (lex_session.lex_incremental)(
        prev.source_id,
        new_source,
        damage,
      )
      let reuse_cursor = ReuseCursor(
        prev.syntax.cst_node(),
        last_reuse_meta,
        eff_damage,
      )
      let (snapshot, reuse_meta, names) = run_incremental_parse(
        prev.source_id,
        new_source,
        prev.revision + 1,
        owner,
        lex,
        token_interner,
        last_names,
        reuse_cursor,
      )
      last_reuse_meta = reuse_meta
      last_names = names
      snapshot
    }
    let stage_incremental = fn(
      prev : ParseSnapshot,
      new_source : String,
      damage : DamageRange,
    ) -> (ParseSnapshot, () -> Unit) {
      let (lex, eff_damage, promote_lex) = (lex_session.lex_draft)(
        prev.source_id,
        new_source,
        damage,
      )
      let reuse_cursor = ReuseCursor(
        prev.syntax.cst_node(),
        last_reuse_meta,
        eff_damage,
      )
      // Use a fresh TokenInterner so discarded drafts cannot retain token
      // strings inside the parser's long-lived interner.
      let draft_interner = @seam.TokenInterner()
      let (snapshot, reuse_meta, names) = run_incremental_parse(
        prev.source_id,
        new_source,
        prev.revision + 1,
        owner,
        lex,
        draft_interner,
        last_names,
        reuse_cursor,
      )
      let promote = fn() -> Unit {
        promote_lex()
        last_reuse_meta = reuse_meta
        last_names = names
      }
      (snapshot, promote)
    }
    { initial, reparse_incremental, reparse_full, stage_incremental, }
  }
  { policy, parse_isolated, open_session, _marker: None, }
}

///|
pub fn[T, K] Language::parse_once(
  self : Language[T, K],
  source : String,
  source_id~ : @diagnostic.SourceId = default_source_id,
) -> ParseSnapshot {
  let (syntax, diagnostics) = (self.parse_isolated)(source_id, source)
  {
    source_id,
    source,
    syntax,
    diagnostics,
    reuse_count: 0,
    revision: 0,
    owner: Ref::Ref(()),
  }
}
