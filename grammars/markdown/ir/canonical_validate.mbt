///|
#valtype
priv struct CanonicalFormatStats {
  container_candidates : Int32
  container_expansions : Int32
  candidates : Int32
  search_expansions : Int32
  reparses : Int32
}

///|
#valtype
priv struct CanonicalFormatAttempt {
  result : Result[String, CanonicalFormatFailure]
  stats : CanonicalFormatStats
}

///|
fn canonical_empty_stats() -> CanonicalFormatStats {
  {
    container_candidates: 0,
    container_expansions: 0,
    candidates: 0,
    search_expansions: 0,
    reparses: 0,
  }
}

///|
fn[T] markdown_ir_canonical_max_set_length(sets : Array[Array[T]]) -> Int32 {
  let mut maximum = 0
  for set in sets {
    maximum = maximum.max(set.length())
  }
  maximum
}

///|
fn canonical_search_stats(
  search : CanonicalSearchState,
  reparses : Int32,
) -> CanonicalFormatStats {
  {
    container_candidates: markdown_ir_canonical_max_set_length(
      search.container_seen_markdown,
    ),
    container_expansions: markdown_ir_canonical_max_set_length(
      search.container_expanded_assignments,
    ),
    candidates: search.seen_markdown.length(),
    search_expansions: search.expansions,
    reparses,
  }
}

///|
fn CanonicalFormatAttempt::into_markdown(
  self : CanonicalFormatAttempt,
) -> String raise CanonicalFormatFailure {
  guard self.stats.container_candidates >= 0 &&
    self.stats.container_expansions >= 0 &&
    self.stats.candidates >= 0 &&
    self.stats.search_expansions >= 0 &&
    self.stats.reparses >= 0 else {
    abort("canonical formatting statistics must be non-negative")
  }
  match self.result {
    Ok(markdown) => markdown
    Err(failure) => raise failure
  }
}

///|
fn contains_task_list_item(ir : Node) -> Bool {
  match ir.node {
    ListItem(_, _, _, _, Some(_)) | OrderedListItem(_, _, _, _, Some(_)) => true
    _ => ir.children().iter().any(contains_task_list_item)
  }
}

///|
fn canonical_candidate_matches(
  source_id : @diagnostic.SourceId,
  expected : CanonicalSemantic,
  markdown : String,
  extensions~ : Extensions = Extensions::none(),
) -> Bool {
  let (cst, diagnostics) = @cst.parse(source_id, markdown)
  let reparsed = from_syntax(
    source_id,
    @seam.SyntaxNode(cst),
    diagnostics~,
    extensions~,
  )
  match canonical_semantic(reparsed) {
    Some(actual) => actual == expected
    None => false
  }
}

///|
fn canonical_format_attempt(
  source_id : @diagnostic.SourceId,
  ir : Node,
  limits : CanonicalFormatLimits,
) -> CanonicalFormatAttempt {
  match ir.node {
    Document(_) => ()
    _ =>
      return { result: Err(ExpectedDocument), stats: canonical_empty_stats(), }
  }
  match first_canonical_opaque(ir) {
    Some((kind, origin)) =>
      return {
        result: Err(OpaqueNode(kind, origin)),
        stats: canonical_empty_stats(),
      }
    None => ()
  }
  let expected = match canonical_semantic(ir) {
    Some(expected) => expected
    None =>
      return { result: Err(Unrepresentable), stats: canonical_empty_stats(), }
  }
  let extensions = if contains_task_list_item(ir) {
    Extensions::task_list()
  } else {
    Extensions::none()
  }
  let plan = canonical_choice_plan(ir)
  let (candidate_limit, _) = canonical_document_search_limits(plan, limits)
  for search = canonical_search_start(ir, limits), reparses = 0 {
    match canonical_search_next_layer(search, ir) {
      CandidateLayer(next, candidates) => {
        let mut layer_reparses = reparses
        for candidate in candidates {
          if layer_reparses >= candidate_limit {
            return {
              result: Err(
                SearchLimitExceeded(
                  observed=candidate_limit + 1,
                  limit=candidate_limit,
                ),
              ),
              stats: canonical_search_stats(next, layer_reparses),
            }
          }
          layer_reparses = layer_reparses + 1
          if canonical_candidate_matches(
              source_id,
              expected,
              candidate.markdown,
              extensions~,
            ) {
            return {
              result: Ok(candidate.markdown),
              stats: canonical_search_stats(next, layer_reparses),
            }
          }
        }
        continue next, layer_reparses
      }
      Exhausted(done) =>
        break {
          result: Err(Unrepresentable),
          stats: canonical_search_stats(done, reparses),
        }
      ExpansionLimited(done, failure) =>
        break {
          result: Err(failure),
          stats: canonical_search_stats(done, reparses),
        }
    }
  }
}

///|
/// Canonically format one semantic MarkdownIR document and prove the result by
/// reparsing it through the normal Markdown parser and diagnostic-aware
/// MarkdownIR lowering path.
///
/// A successful result preserves position- and surface-independent document
/// semantics. Non-document roots, opaque nodes, unrepresentable trees, and
/// bounded-search exhaustion return structured failures.
pub fn canonical_format(
  source_id : @diagnostic.SourceId,
  ir : Node,
) -> String raise CanonicalFormatFailure {
  canonical_format_attempt(source_id, ir, canonical_default_limits()).into_markdown()
}
