# Changelog

Notable user-facing changes to Loom and its sibling modules.

## Unreleased

### Added

- `SyntaxContext::relex(lexer, until?, immediately?)` reads what comes next with another `Lexer[T]`, where only the parser knows how the source has to be read: regular expression literals, the `>>` that closes two type arguments, template text, embedded languages. Nodes around such text are reused as a whole.
- `Language::stateful` constructs a `Language[T, K]` whose `SyntaxContext[T, K, S, N]` carries a typed `Eq` inherited state `S` and optional node-local reuse key `N` (`key? : N` on `node` / `recover`), both erased from `Language[T, K]`, `Parser`, and `@loom_reactive.Parser`.
- `Language` and `Language::stateful` accept an optional `max_depth`, paired with `SyntaxContext::depth_exceeded()`, tracking the deepest depth checked inside each reusable subtree so reuse is rejected only when nesting would exceed `max_depth` (#1084).
- `Language` and `Language::stateful` accept optional `Definitions(names~, may_occur?)`, for grammars in which text depends on a definition anywhere in the document. The parser asks `SyntaxContext::is_defined(name)`, and an edited definition parses again only the nodes that asked for its name, and those around them. `SyntaxContext::collecting_definitions()` marks the run that only collects the names.
- Incremental `Draft` staging with O(1) parse promotion across `core/loom`, `core/reactive`, and `examples/graph-dsl` (#1088):
  - `@loom.Draft` (read-only `pub struct` with public `source_id`, `source`, `syntax`, `diagnostics`, `reuse_count`, `base_revision` fields and `priv` internal state), `Parser::draft_changes`, `Draft::ensure_fresh`, `Draft::commit`, and `@loom.StaleDraft` stage a `@text_change.ChangeSet` incrementally without mutating committed parser state and promote the staged parse in O(1) without re-parsing.
  - `Show` / `to_string` implementations on `@loom.SourceMismatch` and `@loom.StaleDraft`.
  - `@loom_reactive.Draft` (read-only `pub struct`), `Parser::draft_changes`, `Draft::commit`, `LastGood::evaluate`, and `LastGood::apply_if_accepted` evaluate and commit candidates with a single incremental parse and O(1) parse promotion; `@loom_reactive` re-exports `@loom.SourceMismatch` and `@loom.StaleDraft` via `pub using`.
  - `LiveGraph::preview_changes` exposes isolated candidate evaluation for Graph DSL proposals.
- `@testing.assert_snapshot_covers_source` checks a `ParseSnapshot` against its own source: the tree text is the source, and no token boundary or diagnostic range splits a surrogate pair. `assert_changes_match_full_parse` applies it to the full parse (#1126).

### Changed

- A lexer diagnostic without a length that stands where one token ends and the next one starts is no longer lost or doubled after an edit.
- Markdown decides links in the parser, which now knows the defined labels. Brackets pair as in CommonMark near undefined references, raw HTML, code spans and unclosed targets, and a `LinkNode` is always a real link, also for syntax highlighting (#1080). Editing a definition parses again the blocks that use its label.
- Markdown lowering no longer takes exponential time on nested undefined references (#1143).
- **Breaking:** the Markdown lexer emits `EscapedDelimiter`, and the CST has `EscapedDelimiterToken`, for a backtick or `>` behind the backslash that escapes it. The raw numbers of the kinds after `TextToken` moved up by one.
- **Breaking:** the `content_origin` of a Markdown code span or inline HTML is `None` whenever the start of one of its lines was left out of its value. Indentation in a paragraph outside any container used to be an exception.
- **Breaking:** `ReferenceLinkOpenerNode` is removed from the Markdown syntax kinds. In MarkdownIR, neighbouring pieces of literal text are one `Text` node, and the canonical formatter writes fewer backslashes.
- Target MoonBit compiler/core `1.0.0-rc3+59b6157b9` in CI and agent setup.
  Types whose fields were all private are now declared without `pub`, as rc3
  asks. Their fields were never accessible, so callers do not change.

- Breaking: a lexer now has to cover its source exactly, and `LexStep` can no longer express the two ways to miss it (#1126).
  - Removed `LexStep::Done`. Loom calls a step only while input remains, so `Done` was either unreachable or cut off the rest of the source without a diagnostic. Migration: delete the end-of-input check at the start of the step.
  - Added `LexStep::UnexpectedChar(message~)`. Loom measures the character, keeps surrogate pairs together and appends the character to the message. Migration: use it instead of `Invalid(offset=0, len=cur.next_cu_len(0), ...)`.
  - A lexer whose tokens do not reach the end of the source aborts. This includes a `Lexer::chunked` step that does not advance, which used to drop the rest of the source.

- Breaking: replaced `ParsePreview` / `Parser::preview_changes` with incremental `@loom.Draft` / `Parser::draft_changes` / `Draft::commit`, moved `StaleDraft` from `@loom_reactive` to `@loom` (re-exported via `pub using`), and replaced `@loom_reactive.Draft` getter methods (`draft.source()`, etc.) with read-only struct fields (`draft.source`, etc.) (#1088).

- Breaking: split `dowdiness/markdown/syntax`'s `SyntaxKind::CodeBlockNode` into `FencedCodeBlockNode` and `IndentedCodeBlockNode`, eliminating CST ambiguity between fenced and indented code blocks in incremental reuse, lowering, and semantic roles.

- Breaking: replaced `ReuseScope` and `SyntaxContext::with_reuse_scope` with typed `SyntaxContext[T, K, S, N]` inherited state (`state()`, `with_state(...)`) and node-local keys (`node(kind, key?, body)` / `recover(kind, sync_at~, key?, body)`):
  - `with_state` replaces the active state by value (restoring on exit) rather than chaining 32-bit hashes, and node reuse compares states by exact `Eq`.
  - Removed the unused public `parse_block_expr` export from `dowdiness/lambda`.
  - JSON, HTML, and JSX now enforce their nesting limits through `Language(max_depth=512)` and `ctx.depth_exceeded()`, fixing missing nesting-limit errors when edits wrap reused subtrees (#1084). Because `max_depth` counts simultaneously open nodes (`node` / `wrap`), JSON objects (which open both `ObjectNode` and `MemberNode` per level) now cap at 256 nested objects instead of 512, while JSON arrays, HTML elements, and JSX elements/fragments remain at 512.

- Breaking: decoupled `dowdiness/markdown` (`DocumentUpdates`, `IncrementalParser`) from `dowdiness/loom_reactive`:
  - `DocumentUpdates::DocumentUpdates(extensions?)` no longer takes a `@loom_reactive.Parser`, and `DocumentUpdates::update(snapshot)` takes a `@loom.ParseSnapshot` directly (usable with `@loom.Parser`, `@loom_reactive.Parser`, or `parse_once`).
  - `IncrementalParser` is now backed directly by `@loom.Parser`, removing `dowdiness/loom_reactive` and `dowdiness/incr` from `dowdiness/markdown`'s module dependencies.

- Breaking: extracted `dowdiness/loom/reactive` (`core/loom/reactive`) into a standalone module `dowdiness/loom_reactive` (`core/reactive`) and renamed `ReactiveParser` to `@loom_reactive.Parser`, so `dowdiness/loom` and pure grammar modules (`dowdiness/json`, `dowdiness/jsx`, etc.) no longer pull `dowdiness/incr` (or its transitive `moonbitlang/quickcheck` dependency) into their module dependency graph (#1056).
  - Migration: add `"dowdiness/loom_reactive@0.1.0"` to `moon.mod`, replace `"dowdiness/loom/reactive"` in `moon.pkg` with `"dowdiness/loom_reactive"`, and update `@reactive.ReactiveParser` / `@reactive.*` references to `@loom_reactive.Parser` / `@loom_reactive.*`.

- Breaking: in the Lambda grammar, an empty block `{}` is a Unit-valued block
  rather than an error. The parser no longer reports "Empty block expression";
  `syntax_node_to_term` folds `{}` to `Module([], Unit)` (and a definition
  initializer or function body to `Unit`), and the typed converter produces
  `Unit`. This matches a defs-only block, whose missing body was already Unit.
  An unclosed `{` without content stays an error, now `Error("unclosed block")`.

- Breaking: `print_term` and the Lambda pretty-printer write Unit as `{}`
  instead of `()`, which never parsed, and leave a Unit body out of its block
  (`{ let x = 1 }`). Printed Unit terms therefore parse back.

- Breaking: `Candidate[Model]` now exposes flat revision-agnostic fields (`source_id`, `source`, `syntax`, `diagnostics`, `last_accepted`, `edits`) and implements `@diagnostic.SourceResolver` directly so analyzers evaluate committed snapshots and speculative previews uniformly without depending on parser revisions or reuse telemetry.

- Breaking: the last-good semantic API is renamed around what it keeps and
  now settles eagerly. See
  [ADR 2026-12-21](docs/decisions/2026-12-21-last-good-model-api.md).
  - **Attaching and reading.**
    `ReactiveParser::watch_semantic(evaluate) -> SemanticWatch` becomes
    `keep_last_good(analyze) -> LastGood[Model, Reason]`.
    - The parser runs the analyzer immediately and on every
      `apply_changes` / `replace_source`, before publishing the new snapshot.
    - `LastGood::state() -> ModelState` replaces `evaluate()` and
      `last_state()`. It is always current and never optional.
    - `LastGood::detach()` stops analysis. When the last handle detaches,
      the parser stops recording edit history.
    - Editing, attaching to, or detaching from a parser while it is updating,
      from a lexer, grammar, analyzer or reactive listener, aborts.
  - **Analyzer.** The analyzer is an `Analyzer = (Candidate) -> Verdict`.
    - `Candidate` names the `snapshot`, the `last_accepted` model, and the
      `edits : EditHistory` between them.
    - `Verdict::{Accept, Reject}` replaces `AnalysisDecision`.
  - **Model state.**
    - `AcceptedModel { model, snapshot }` replaces `Accepted { value, .. }`.
    - `ModelState::{Accepted, Rejected(reason~, snapshot~, last_accepted~)}`
      replaces `AnalysisState::{Current, Rejected(revision~, source~, ..)}`.
      `ModelState::last_accepted()` returns the most recent good model in
      either case.
  - **Edit history.** `EditHistory::{Recorded(edits), Lost}` passes the
    ordered `ChangeSet`s since the last acceptance, rejected ones included,
    instead of one composed `ChangeSet`.
    - `EditHistoryLimit::{KeepWhileNeeded(recent~), KeepRecent(n)}` configures
      retention on `ReactiveParser` (default `KeepWhileNeeded(recent=256)`):
      edits needed by any attached `LastGood` handle are retained across
      invalid stretches and automatically reclaimed once all handles advance or
      detach, while `KeepRecent(n)` enforces a hard cap. History is `Lost`
      after `replace_source` or past a `KeepRecent(n)` cap.
    - The private surrogate-safe diff fallback is removed, so analyzers
      choose an explicit policy for lost history.
  - **Direct history queries.**
    `ReactiveParser::edits_between(from~, to~) -> EditHistory` exposes the same
    history as an O(1) zero-copy `ArrayView`. It reports `Lost` when either
    snapshot's `source_id` differs from the parser's. Both snapshots must come
    from the same parser.
  - **Identity baselines.** `@projection.IdentityBaseline[Key, Id]` (and
    `LeafSpan[Key]`, `IdentifiedLeaf[Key, Id]`, `StringIdPool[Key]`)
    parameterize over a generic `Key` and provide orthogonal tracking
    operations: `from_leaves`, `follow_or_rescue` (heuristic overlap rescue),
    `follow_untouched` / `surviving_after` + `reconcile_exact` +
    `follow_untouched_range` with `EdgeEdit::{KeepId, RetireId}` (strict causal
    survival), and `rematch_by_unique_key` (lost history; keeps an ID only for
    a key unique on both sides).
    - `advance`, `realign`, `realign_steps` and `realign_items` are removed.
      Pass a single edit as `[edit][:]`, and pair returned leaves with items by
      index.
    - `examples/json-settings` and `examples/graph-dsl` follow the new
      pattern.
- Breaking: remove the in-repo `libs/text-change` module and adopt the shared
  `dowdiness/text_change@0.2.0` package across `core/loom`, `grammars/*`, and
  `examples/*`. `core/loom/projection` delegates range projection directly to
  `ChangeSet::project_range`, `grammars/markdown` replaces
  `IncrementalParser::update(source, changes?)` and `UpdateError` with `apply_changes(changes)` / `replace_source(source)`,
  and `examples/graph-dsl` replaces `SourceReplacement::to_text_change` with
  `SourceReplacement::to_edit`.

- Target MoonBit compiler/core `1.0.0-rc1+3c0520448` in CI and agent setup,
  with current iterator/set APIs and warning-clean lexer tests.
- Correct Markdown list-item padding: padded headings, quotes, ordered lists,
  fences and HTML become nested blocks; five or more padding columns produce
  indented code. Also fix tab-indented nested quotes, dash/backtick paragraph
  continuations and empty nested list items.
- Keep incremental parsing consistent with a full parse when emptying the first
  list item or absorbing lazy continuation lines into the last item.
- Markdown re-lexes a mid-line edit locally again once the line's first plain
  character ends its block prefix, via the new resumable
  `MarkdownLexMode::InlineAfterLineAnchor`. Same-line list-prefix fixes had
  made every such edit re-lex its whole line (a 1,000-character paragraph line:
  95 µs → 8.4 µs per edit cycle). Breaking: `MarkdownLexSession::step` can
  return `InlineAfterLineAnchor` where it returned `Inline`, and exhaustive
  matches on `MarkdownLexMode` need the new variant.
- Breaking: `markdown_lex_step` and `markdown_mode_lexer` are no longer public.
  Use `MarkdownLexSession::step` for detached stepping and `tokenize` for a
  full token stream.
- Breaking: `seam` replaces the 16 per-scope `*_of_kind` cardinality helpers on
  `SyntaxNode` and `ElementGroup` with reusable `token_query(kind)` /
  `child_query(kind)` returning `ElementQuery[T]` (`.iter`, `.expect_none`,
  `.optional`, `.required`, `.required_many`).
- Breaking: `diagnostic` moves `source_id : SourceId` onto `DiagnosticFix` with
  labeled constructor arguments (`title~`, `applicability~ = MaybeIncorrect`,
  `edits~`), removes `MultiSourceDiagnosticFix`, returns `ArrayView[TextReplacement]`
  from `DiagnosticFix::edits`, narrows `TextReplacement` to
  `(range : TextRange, replacement : String)` and range-error payloads to
  `TextRange`, and rewrites `DiagnosticFix::apply` with a single-pass
  `StringBuilder`.
- Breaking: `Diagnostic::labels`, `Diagnostic::notes`, and `Diagnostic::fixes`
  now return `ArrayView[...]` instead of copying `Array[...]`; remove unused
  `DiagnosticSeverity::all()`.
- Add infallible `TextRange::at(offset : TextOffset)` for zero-width insertion
  ranges.
- Breaking: `loomgen` parses MoonBit `#loom.*` attributes directly without
  rewriting multiple `#loom.*` annotations on a single line; place one
  attribute per line following standard MoonBit syntax.

### Added

- Mode-lexer factories accept `resumable_mode`; `ModeRelexState` accepts
  `resume_index` and exposes `resume_index()` so edits can restart at a
  language's safe lexical boundary.
- `Parser::attach_semantic` and the `SemanticAnalysis`, `SemanticDecision`,
  `SemanticStatus`, `SemanticSnapshot`, `SemanticAccepted`, `SemanticObservation`
  and `SemanticChange` APIs. Core publishes a semantic value and matching source
  baseline together; callers choose settlement and explicit fault retry.
- `SettingsAttachment::retry()` retries the latest source after a semantic fault.
- Opt-in parser reuse dependencies: `LanguageSpec::new` accepts
  `track_reuse_dependencies`; `ParserContext` exposes exact entry-context scopes
  and explicit source observations. Indexed parses can publish an immutable
  `ReuseDependencies` sidecar for the next reuse cursor.
- Opaque `EventCheckpoint` snapshots with `EventBuffer::checkpoint` and
  `EventBuffer::restore` for rolling back appended events and retroactive marks.

### Fixed

- Markdown reads the lines of a paragraph as CommonMark does, without quote markers and indentation: in code spans and inline HTML (#1151), in link titles (#1152), and in reference definitions, which can now span lines in a block quote (#1150). A line break in a title is always `\n`.
- Markdown keeps a tab before a line break and drops blanks at the end of a paragraph or heading (#1153).
- A Markdown code span can open right behind an escaped backtick, as in ``` \``a` ``` (#1149).
- Backticks inside a Markdown code span have the role of its content, not of a delimiter.
- A non-BMP character such as an emoji inside a JSX tag no longer disappears from the tree, and later edits no longer reuse the wrong node after it. JSX reports it as one error whose range can be rendered (#1126).
- The tree, `SyntaxContext::current_text` and `LexCursor::text` keep exactly the code units of each token, even when a lexer ends a token inside a surrogate pair (#1126).
- Markdown decides in one place whether a line continues a paragraph or opens a
  block, for blockquotes of every depth, list items and lists inside quotes. It
  consumes the container markers the line carries and measures the rest from the
  innermost container the line still belongs to. HTML changes for documents that
  were read differently from CommonMark:
  - An ordered marker outside a bullet item opens a list whatever its number is
    (`- a` then `2. b`), and one inside an item's paragraph is text unless its
    list starts at one (`- a` then `  2. b`). Both used to do the opposite.
  - A block opener that lines up with an outer list item closes the nested
    lists, instead of joining their last paragraph.
  - A blank line ends a nested quote (`>> a`, blank, `>> b` is two quotes), and
    an empty quoted line ends a nested paragraph.
  - Setext underlines in quotes accept up to three columns of indentation and
    apply to multi-line, lazy and nested text, and a later paragraph of a list
    item can be a setext heading.
  - Tabs after a quote marker or a quoted list marker reach the source tab
    stops.
  - A list nested on its item's own line inside a quote keeps its later lines.
  - A list item keeps every following block that is indented to its content,
    such as a heading after a nested list, an empty quote, or a block after a
    setext heading. These used to land outside the item.
  - Text after a reference definition cannot open a block that would not
    interrupt a paragraph, such as `2. x` or `<b>`, and a definition may be
    indented as far as its container allows (`- a`, blank, `    [a]: x`).
  - Quoted indented code is measured from each line's own marker. Markers at
    another column than the first used to end up in the code.
  - Raw HTML blocks of type 7 (`<b>`) open in list items, and blocks of types 6
    and 7 in quotes and items end with their container.
- A line break in the text of a Markdown link or image description is a soft or
  hard break. It used to vanish and join the words around it. An escaped `>` in
  link text loses its backslash.
- A link reference definition ends with its paragraph. It no longer takes the
  line that opens the next block.
- An edit in a paragraph reparses the links and emphasis whose delimiters now
  pair differently. They used to be reused if their own text was the same.
- Markdown parsing and lowering no longer abort on an ordered marker inside
  inline HTML, on links that overlap other links, code, autolinks or inline
  HTML, on a backslash that closes inline HTML, or on a hard break that opens a
  paragraph after indented fence-like code.
- An edit that moves a quoted list to another column reparses its items.
- An edit no longer leaves a tree or diagnostics that differ from a full parse
  in these cases (#1081):
  - MoonBit: the error for an unclosed item header vanished when the edit was
    elsewhere. The header node now holds the `IncompleteToken`, not the item.
  - MoonBit: `b + c` stayed one operand after `g *` was typed in front of it.
  - Lambda: a parameter list kept from `fn` to an arrow function, or an
    expression moved into or out of a `let` initializer, was reused as it was.
  - Markdown: a link reference definition did not grow over a title that the
    edit closed.
- The Markdown lexer emits `HtmlBlockOpen` for type 7 HTML after a list marker,
  and one `BlockQuoteMarker` per `>` on the lines of a quoted fence. Code that
  reads the token stream or the CST sees the new tokens.
- Incremental reuse no longer produces a tree that differs from a full parse
  after a pure deletion at a node boundary or after a sequence of edits. The
  follow-token lookup skipped the deleted token, a node whose last token merged
  with the text after the deletion was reused, and the old-token cache kept
  stale tokens across edits. Old follow tokens are now looked up in the
  immutable old CST for each edit, in old-tree coordinates, so nothing is
  carried between edits or offset-mapped: the first few lookups walk the tree
  and later ones use a table built from it. Known remaining case: a
  node ending in error recovery can still be reused when an edit follows
  several separator tokens.
- Parser rollback restores children moved by speculative `start_at` wrapping,
  including nested same-kind/same-span dependency occurrences. It also undoes
  claims on earlier event marks, preventing unbalanced CSTs and allowing a
  restored mark to be claimed by another alternative.

- Markdown quoted list items retain nested lists, headings, fenced and indented
  code, HTML, and paragraphs after quoted blank lines inside the owning item.
  Continuation tabs use physical columns; indented code consumes every enclosing
  quote marker, and HTML stops when its line leaves the list item. HTML lowering
  removes list-owned indentation while preserving relative content indentation.
  List-owned quotes stop before root-level quote markers; nested fence prefixes
  preserve literal quote characters and list-owned indentation. Fresh, keyed,
  and document-update IR agree across prefix, indentation, and body edits and
  their reversal through both incremental edit APIs (#966, #967).
  Quoted lists, items, and code now reuse certified unchanged nodes rather than
  disabling reuse by node family. Certification includes failed lookahead,
  inherited ownership/indentation context, and the lexer's retokenized range.

- Markdown list items inside blockquotes now keep their continuation lines.
  A quoted line that continues the item's paragraph stays in the same list item
  instead of lowering as a sibling paragraph of the quote, including lazy
  (unquoted) continuation, ordered items, hard breaks, and nested blockquotes.

- Markdown list-item inline sequences now resolve shortcut references,
  emphasis-boundary references, and images through a shared collector.
  Paragraphs inside blockquotes and lists normalize whitespace before deferred
  reference completion, keeping fresh and keyed IR text and source origins in
  agreement. Definition-only list paragraphs retain their empty source anchors.

- Repeated identical single-token CST nodes now share a bounded, build-local
  reference, reducing GC pressure on adversarial Markdown opener runs without
  changing syntax, token provenance, or performance-gate thresholds.
- Failed incremental edits no longer change the parser's internal source before
  parsing succeeds. Reapplying the already-published source after a failure stays
  a no-op instead of fabricating a semantic revision; edits before the first parse
  preserve the original source on failure as well.

### Removed

- `OldTokenCache`, `ReuseCursor::get_old_token_cache` and the
  `old_token_cache` argument of `ReuseCursor::new`/`new_with_edit` and the
  example `make_reuse_cursor*` helpers. Reuse checks no longer keep a token
  table between edits.

- **Breaking diagnostic API cleanup:** removed `DiagnosticSource`,
  `DiagnosticSourceFile`, the callback-holder `SourceProvider`, and the
  `Diagnostic::lexer_error*` parser convenience methods. Loom now exposes
  `lexer_diagnostic` / `lexer_diagnostic_at` as parser-owned adapters.

- **Breaking `@core` API removal:** `ParserContext::lex_mode()` and
  `ParserContext::set_lex_mode(Int)` are removed. Persistent lexer-decided modes
  should use `ModeLexer`/`ModeRelexFactory`; explicit parser-directed goals
  should use `GoalTokenSource`. The unused private checkpoint state was
  also removed.

### Changed

- Dependency-aware parser checkpoints retain a shared parent-linked frame chain
  instead of copying every open dependency frame. Rollback preserves failed
  lookahead observations and the existing parser-state contract while reducing
  checkpoint allocation.

- CI and scheduled benchmarks now use MoonBit `0.10.14+7d59c7ec9`.
  Source formatting and strict-warning compatibility follow that toolchain.
  Existing trait implementations use explicit `pub extend` declarations where
  MoonBit 0.10.14 requires public method visibility; the generated interfaces
  gain callable methods without removing existing types or methods. Loomgen
  emits these declarations for generated syntax kinds and tokens.

- `examples/markdown` now passes all 652 CommonMark 0.31.2 examples through the
  clean CST-to-MarkdownIR-to-HTML pipeline. Type 6 HTML blocks that begin after
  blockquote or list markers retain their container boundaries in direct and
  incremental parsing.

- JSON settings uses core-owned semantic publication while retaining its
  document/projection and ordinary eager ID policy. **Exhaustive-match change:**
  `SettingsState::CandidateBlocked` distinguishes candidate exceptions from
  `GraphBlocked`. Parser updates can succeed while semantic state reports a
  fault; last-good remains available and the next edit can continue normally.

- **Breaking block-reparse configuration and parser contract:**
  `BlockReparseSpec` is now opaque and constructed with
  `BlockReparseSpec::new`. Existing grammars keep strict-interior admission by
  omitting `may_reparse_boundary`; grammar-owned boundary admission remains an
  optional fail-closed preflight. Every selected isolated parser must consume
  its complete stream and emit exactly one same-kind replacement node. A parser
  that previously left residue or emitted ambiguous output now falls through
  instead of splicing a partial first node. The public `reparse_block` token
  bound now includes `Eq`, matching the equality already required by normal
  complete-lex validation and parser factories.

- **Breaking CST metadata ownership boundary:** `CstNode` fields are private,
  public construction copies children, and every node retains an immutable
  `CstMetadataPolicy`. Reconstruction and event builders require a policy and
  reject mixed metadata domains with catchable `Failure`; parser facades
  propagate that failure. Use `CstNode::new_unclassified` or
  `CstMetadataPolicy::unclassified()` for language-agnostic trees. `CstFold`
  now keys its cache by `CstNode`, `tree_diff` verifies structural equality,
  and the private numeric node hash is no longer a persistent identifier.
  Root reconstruction uses `CstNode::with_replaced_root` to validate the
  replacement domain without exposing policy state.

- **Breaking mode-relex ownership boundary:** mode-aware token buffers are now
  constructed with `TokenBuffer::new_from_mode_relex` and a retained
  `ModeRelexFactory`. Custom relex callbacks receive opaque `OldTokenStarts`
  instead of a mutable offset array and return validated `ModeRelexResult`
  values. Invalid partial output discards the session and retries through a
  fresh factory session without partially committing parser-visible state.

- **Breaking diagnostic naming:** `Diagnostic` construction/access now uses
  `origin` and `DiagnosticOrigin`; rendering receives any `SourceResolver`, and
  coherent rendering inputs use `SourceSnapshot`.

- `examples/markdown` adds
  `experimental_markdown_ir_canonical_format_checked`, which formats a
  semantic `MarkdownIR::Document` through a finite, deterministic candidate
  search and accepts output only after `parse_cst` plus diagnostic-aware
  MarkdownIR lowering reproduces the same position- and surface-independent
  document semantics. It returns structured failures for non-document roots,
  opaque recovery/unsupported nodes, unrepresentable input, and exhausted
  search limits. The existing string-returning formatter delegates to this
  checked path for semantic documents while preserving its legacy unchecked
  behavior for subtree and opaque compatibility inputs.

- **Breaking `examples/markdown` token/CST shape change:** CommonMark emphasis
  is now resolved by a private parser-owned delimiter-run pass for `*` and `_`,
  including Unicode-aware flanking and unmatched/partial runs. Inline lexing
  emits one `Token::Star` per unescaped `*` (and no longer emits
  `Token::StarStar` for inline `**`) and adds `Token::Underscore`. Matched
  emphasis boundaries are emitted as `EmphasisDelimiterToken`; unmatched,
  escaped, and unused marker portions are ordinary `TextToken`s rather than
  recovery errors. `UnderscoreToken` and `EmphasisDelimiterToken` use append-only
  raw kinds 39 and 40; existing variants and raw IDs remain available. CST/role
  consumers should identify editable emphasis boundaries by token kind, not by
  marker spelling.

- **Breaking `examples/markdown` CST API:** `SyntaxKind::HeadingMarkerToken`
  has been split into `AtxHeadingMarkerToken` and
  `SetextHeadingUnderlineToken`. Consumers that match the old variant or query
  `direct_token_of_kind(HeadingMarkerToken.to_raw())` must query the
  form-specific kind: use `AtxHeadingMarkerToken` for `#` prefixes and
  `SetextHeadingUnderlineToken` for `=`/`-` underline lines.
  `Token::HeadingMarker(Int)`, `HeadingNode`, and
  `MarkdownRole::HeadingMarker` are unchanged.

- `examples/markdown`: improved CommonMark tab handling for list and
  blockquote indentation, including tab-expanded nested list markers and
  container-relative indented code blocks.

- **`dowdiness/loom/core` — `@core` package surface reduction (Stage A1):**
  `ProjectionIdentityBaseline`, `ProjectionIdentityTracker`, `ProjectionLeaf`,
  `StableProjectionLeaf`, `ProjectionStringIdAllocator`, and the four
  `realign_projection_*` functions are removed from the `@core` package's
  public `.mbti`. They are now in the new `dowdiness/loom/projection` package
  and continue to be re-exported unchanged by the `dowdiness/loom` facade.
  **No change required for code that imports via `@loom.*`** — the facade
  surface is identical. Direct `@core.ProjectionIdentity*` importers must
  switch to `@loom.*` or `@projection.*`.

- `dowdiness/seam`: hardened source-span/reuse APIs before stabilization.
  `CstToken::is_source_backed` is the stable token-provenance predicate;
  `CstToken::unsafe_backing_source`,
  `EventBuffer::push_parser_reuse_node_rebased*`, and
  `EventBuffer::push_parser_synthetic_zero_width_token` carry explicit
  unstable, parser-owned naming. The older `CstToken::source`,
  `EventBuffer::push_reuse_node_at*`, and
  `EventBuffer::push_synthetic_zero_width_token` names are deprecated
  compatibility aliases.

### Added

- **`dowdiness/diagnostic`:** new parser-independent module for validated UTF-16
  offsets/ranges, structured diagnostics, source-qualified labels, line
  indexing, deterministic plain rendering, and atomic single-source fixes. The
  open `SourceResolver`, `TextDisplay`, and `ToDiagnostic` traits support
  external source stores, presentation policy, and application-defined errors
  without a Loom dependency. Loom's `LexError` is the first production
  `ToDiagnostic` implementation. The default plain renderer remains
  code-unit-compatible and the production module remains MoonBit-core-only.

- **`dowdiness/diagnostic_moji`:** new opt-in adapter that renders structured
  diagnostics with `dowdiness/moji` display cells for Unicode marker alignment,
  deterministic four-column tab expansion, combined display units, and visible
  markers for non-empty zero-width spans.

- **`dowdiness/diagnostic_pretty`:** new opt-in adapter that converts structured
  diagnostics into width-aware `dowdiness/pretty` layouts with typed severity,
  code, source, gutter, label, and note annotations. Unicode display-cell
  measurement, configurable tabs, and East Asian Ambiguous-width policy come
  from `dowdiness/moji`; ANSI, HTML, themes, and terminal detection remain
  separate consumers.

- **`dowdiness/moji`:** added grapheme-aware terminal display measurement.
  `display_width` and `display_units` combine moji's UTF-16 grapheme boundaries
  with UAX #11 widths, explicit East Asian Ambiguous policy, absolute tab-stop
  expansion, zero-width units, and non-additive ligature grouping. Width-table
  Unicode versioning is exposed independently from segmentation data.

- **`dowdiness/loomgen` — M16 EBNF subset: `~` (Emit), `!` (EmitOr), `@until` (ErrorUntil):**
  Postfix `Token~` lowers to `Expr::Emit(token, kind)` — silently skip if absent.
  Postfix `Token!` lowers to `Expr::EmitOr(token, kind, msg)` — emit diagnostic + placeholder if absent.
  `@until(Token)` / `@until(T1 | T2)` lowers to `Expr::ErrorUntil(Pred::IsToken/OneOf, msg)` — consume until synchronization point.
  All three syntaxes available in `#loom.rule` annotations and `.loomgrammar` files.
  Golden fixture + parity test added under `fixtures/rule_emit_fixture.*`.

- **`dowdiness/loomgen` — default lex patterns for `#loom.ident`, `#loom.literal`, `#loom.trivia` (#635, #641):**
  Token variants annotated with `#loom.ident`, `#loom.literal`, or `#loom.trivia` no
  longer require an explicit `#loom.pattern("...")` annotation. The generated lexer
  uses sensible defaults: `[a-zA-Z_][a-zA-Z0-9_]*` for identifiers,
  `[0-9]+(\.[0-9]+)?` for literals, and `[ \t\r\n]+` for trivia. Explicit
  `#loom.pattern` still overrides with a custom regex. `#loom.custom_lex` variants
  are unaffected (no default pattern emitted).


### Fixed

- **`dowdiness/loom/core` — detached boundary reparsing rejects malformed lex
  spans:** grammar-admitted boundary candidates now validate parallel arrays,
  source bounds, monotonic non-overlapping spans, and exact trailing EOF sentinel
  identity and placement before isolated parsing. Equal-length overlap/gap
  cancellation and non-EOF raw-kind aliases can no longer pass the replacement
  checks with divergent CST output. A failed boundary-only attempt resumes at
  the enclosing strict candidate that existed before boundary admission;
  selected strict failures retain their no-widen fallback. Strict-interior sparse
  token streams retain their compatibility path.

- **`dowdiness/loom/core` — bounded long-lived `CstFold` cache retention
  ([#782](https://github.com/dowdiness/loom/issues/782)):** the memoized CST→AST
  fold now compacts its private cache every 64 folds, retaining entries
  reachable from the current CST and releasing deleted historical subtrees.
  Structural collision verification and descendant warming remain unchanged.

- **`examples/html` — infinite loop on a stray close tag; native `moon test` no longer hangs (#646):**
  `parse_html_root`'s fallthrough recovery called `skip_until(is_sync_point)`,
  which consumes nothing when the current token is already a sync point. A
  mismatched close tag (e.g. `<div></span>`) leaves a `CloseTag` — itself a sync
  point — at the root, so the recovery loop spun forever at the same position
  (observed as a 100% CPU `tcc @…html.blackbox_test.rspfile` spin under
  `--target native`, and identically under `moonrun` on `wasm-gc`). Switched to
  `skip_until_progress`, which guarantees forward progress by consuming one error
  token when already at a sync point.

- **`dowdiness/loom/grammar` — `@until` no longer emits spurious diagnostic when already at sync point (#636):**
  `ErrorUntil(stop, msg)` now guards `ctx.error(msg)` behind
  `if !stop.matches(ctx.peek())` — when the current token already satisfies the
  stop predicate (e.g. `@until(RBrace)` with `peek = RBrace`), no diagnostic is
  emitted and `skip_until` is skipped. Fix applied to both the interpreter and
  the compiled emission path.

- **`dowdiness/loom/core` — `ParserContext::expect` and `expect_adjacent` no longer emit "emit_token: unexpected EOF" diagnostic:**
  Both functions now skip `emit_token` when at EOF — EOF has no source text to
  emit as a CST token, so attempting to do so produced a spurious diagnostic on
  every well-formed parse that uses `Expect(EOF, ...)` (e.g. every grammar with
  a trailing `EOF` in its root rule). The diagnostic was harmless but added
  noise, obscuring real recovery diagnostics.

### Added

- `dowdiness/loom`: added `ParserContext` grammar-author helpers:
  `emit_current_token`, `current_token_text`, `current_token_range`, and
  `too_many_errors`.
- `dowdiness/loom`: added `ParserContext` node-introspection helpers:
  `current_node_kind()` (returns `K?` — the kind of the most recently opened
  node), `peek_index(n)` (trivia-inclusive token-buffer access), and
  `finish_nodes_until(kind)` (auto-close nodes above a target kind, used for
  HTML-style optional closing tags).
- `dowdiness/loom`: added `finish_nodes_until_inclusive(kind)` —
  like `finish_nodes_until` but also closes the matching node.
  Eliminates the two-step pattern
  (`if ctx.finish_nodes_until(K) { ctx.finish_node() }`).

- **`dowdiness/loom/projection`** — new package containing the stable
  semantic projection-identity subsystem extracted from `loom/core` (Stage A1).
  Depends on `loom/core` data types and `text_change`; the engine
  (`loom/core` parser, `loom/incremental`, `loom/pipeline`) is structurally
  prohibited from depending on it. All projection-identity symbols remain
  accessible via the `dowdiness/loom` facade unchanged.

- `dowdiness/loom`: added `SyntaxGrammar`, `SyntaxParser`,
  `SyntaxSnapshot`, and `new_syntax_parser` for reactive CST/diagnostics
  consumers that do not have an AST fold or whose AST is not naturally `Eq`.
- `dowdiness/loom`: added stable semantic projection identity helpers
  (`ProjectionIdentityBaseline`, `ProjectionIdentityTracker`, `ProjectionLeaf`,
  `StableProjectionLeaf`, `ProjectionStringIdAllocator`,
  `realign_projection_identities`, and `realign_projection_items`) for
  preserving domain IDs across editor edits and malformed-input recovery.
- `dowdiness/seam`: added projection-friendly direct CST query helpers on
  `SyntaxNode`: `direct_token_of_kind`, `direct_tokens_of_kind`, and
  `direct_children_of_kind`. These make direct argument-shape validation more
  obvious for library users and help avoid accidentally accepting nested tokens
  during semantic projection.
- `dowdiness/seam`: added `CstNode::direct_elements_iter` for lazy direct
  visible-child traversal with transparent `RepeatGroup` flattening.
- `dowdiness/seam`: added `SyntaxNode::direct_elements_iter` for lazy
  positioned direct-child traversal as `SyntaxElement`s, reusing the same
  transparent `RepeatGroup` flattening semantics.
