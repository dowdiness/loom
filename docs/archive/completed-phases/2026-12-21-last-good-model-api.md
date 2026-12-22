# Implement parser-owned last-good models

**Status:** Complete
**Branch:** `t3/last-good-api-ergonomics` (commits `e1365b9d`, `dc649289`, `0a10a5d4`, `75b6de2f`, `e8fc9ef9` and the docs commit)
**Authored by:** GPT-6.3-Astra (Codex) after its design review of the ADR; executed in the commit order below.

Decision record:

- [ADR 2026-12-21: Last-good model API](../../decisions/2026-12-21-last-good-model-api.md), which amends [ADR 2026-09-12](../../decisions/2026-09-12-semantic-publication-ownership.md).


Start from #1045 (`4ba39a02`) and the proposed ADR (`36338bf4`). Check the branch tip before each step. Reuse completed work. Keep every commit buildable by moving the minimum consumer edits alongside each breaking signature change. Do not ship aliases, compatibility wrappers or duplicated implementations. Keep the timing change separate from the vocabulary change.

## Validation for each commit

Run the following gate from the workspace root for each of commits 1 through 6. Run interface generation before reviewing the diff, even when no interface change is expected. Format affected files with `NEW_MOON_MOD=0 moon fmt <path>` if necessary. Inspect any unrelated changes separately and keep them out of the commit.

```bash
NEW_MOON_MOD=0 moon check --target all --deny-warn
NEW_MOON_MOD=0 moon info
NEW_MOON_MOD=0 moon test --target wasm-gc core/loom --deny-warn
NEW_MOON_MOD=0 moon test --target js core/loom --deny-warn
NEW_MOON_MOD=0 moon test --target wasm-gc core/loom/projection --deny-warn
NEW_MOON_MOD=0 moon test --target js core/loom/projection --deny-warn
NEW_MOON_MOD=0 moon test --target wasm-gc core/loom/reactive --deny-warn
NEW_MOON_MOD=0 moon test --target js core/loom/reactive --deny-warn
NEW_MOON_MOD=0 moon test --target wasm-gc core/loom/testing --deny-warn
NEW_MOON_MOD=0 moon test --target js core/loom/testing --deny-warn
NEW_MOON_MOD=0 moon test --target wasm-gc examples/json-settings --deny-warn
NEW_MOON_MOD=0 moon test --target js examples/json-settings --deny-warn
NEW_MOON_MOD=0 moon test --target wasm-gc examples/graph-dsl --deny-warn
NEW_MOON_MOD=0 moon test --target js examples/graph-dsl --deny-warn
NEW_MOON_MOD=0 moon fmt --check
bash scripts/check-deps.sh
bash scripts/check-docs.sh
python3 scripts/check-constructor-ratchet.py
git diff --check
git status --short
```

Use custom primary constructors and descriptive secondary factories. Keep all projection imports, even test imports, out of `core/loom/moon.pkg` and `core/loom/reactive/moon.pkg`. Run joint reactive and identity tests under projection. Never hand-edit generated interfaces.

## 1. Isolate the bounded edit log

**Files** — `core/loom/reactive/{edit_log.mbt,reactive.mbt,reactive_test.mbt}`.

The extraction already appears in `e1365b9d`. Verify it in place. Keep the deque, recording flag, first revision and capacity together. The first attachment starts recording at the current revision. Subsequent attachments leave pending history intact. Record only after successful parsing. Restart on every wholesale replacement without enabling a stopped log. Return a copy of the requested interval, with each step relative to its predecessor. Keep both source checks at the parser boundary ahead of the equal-revision shortcut. Introduce stop when the last-detach path uses it in commit 3 to avoid unused warnings.

Run the existing ordered replay, replacement, foreign-document and overflow tests unchanged. Cover reversed endpoints, a strict subrange, an equal endpoint before registration, and a retained result after eviction or reset. Include a failed source-length check followed by a valid edit.

- [x] Run the common gate. Verify `git diff 36338bf4 e1365b9d -- '*.mbti'` is empty and regeneration introduces no interface changes. — `e1365b9d`: `moon info` left `git status` with no `.mbti` change; 65/65 tests.

## 2. Migrate the reactive vocabulary and callback shape

**Files** — `core/loom/reactive/{reactive.mbt,edit_log.mbt,reactive_test.mbt,pkg.generated.mbti}`, `core/loom/projection/semantic_watch_identity_test.mbt`, `examples/json-settings/settings_attachment.mbt`, `examples/graph-dsl/attachment.mbt`.

Move consumers together to `keep_last_good`, `LastGood[Model, Reason]`, the public single-argument `Analyzer` type, read-only `Candidate` and `AcceptedModel` fields, constructible `Verdict`, observable `ModelState`, and `EditHistory`. Use bare constructors when the result type is clear. Distinguish the analyzer action `Accept` from the published state `Accepted`. Keep `model` and its snapshot paired. Include the entire rejected snapshot and reason. Implement `last_accepted()` for both cases. Derive equality and debug where supported without imposing bounds on registration.

Move candidate creation and verdict-to-state conversion into deterministic helpers. With no acceptance, supply an empty recorded sequence even on repeated initial failures. Otherwise call the same guarded lookup as public `edits_between(from~, to~)`. Return an immutable view over owned history independent of later deque mutation. Do not infer missing steps from source text. Keep existing explicit evaluation and cached reads for this commit only, replacing them together in commit 3. Migrate both examples and the word-ID fixture to the new callback and match arms now. Leave projection calls for commit 4.

Migrate the following reactive tests without weakening their assertions.

- “property: SemanticWatch retains last-good model across valid and invalid edit transitions” retains its independent source replay and model oracle.
- “ReactiveParser defaults source_id and derives Eq/Debug on semantic watch types” checks the new debug names and equality.
- “SemanticWatch passes ordered steps across rejected edits” retains initial empty evidence, three ordered edits, the next single edit and wholesale loss.
- “ReactiveParser::history_since returns ordered steps and None after replace_source” and “ReactiveParser::history_since rejects snapshots from another document” cover both labels, both foreign endpoints and equal-revision foreign input.
- “SemanticWatch reports Unavailable once rejected steps exceed the history bound” checks 255 rejections plus recovery as 256 recorded steps and 256 rejections plus recovery as lost.

Add initial rejection, distinct rejected and accepted snapshots, non-Eq model and reason, and retention of a captured history view after reset. Keep the derive_ast backdating property independent of semantic settlement.

- [x] Run the common gate. Review the reactive interface for accidental public helpers, stale names and new constraints. Both examples still build. — `dc649289`: gate green, 94/94 wasm-gc and js.

## 3. Settle eagerly and release registrations

**Files** — the reactive files from commit 2, the word-ID fixture, both example attachments and the proposed ADR's publication section.

1. Store heterogeneous registrations as ordered, privately identified callbacks closing over typed state and the analyzer. Keep the parser out of the callback capture where possible by passing snapshot and history lookup explicitly. A handle needs only its state and a removable registration link. Clear that link on detach so a frozen handle need not retain the parser, analyzer or siblings. Use stable tokens independent of array positions.
2. Guard the parser before starting registration, parsing, history changes or active detachment. Hold the guard through initial analysis and through the whole update including runtime notifications. Reject reentrant same-parser apply, replace, attach and active detach with operation-specific aborts before mutation. Contract violations are fatal. Ordinary semantic failures return Reject. Preserve the typed SourceMismatch path and release the guard on a raised update. Do not catch aborts or promise recovery from them.
3. On the first registration start the log. Analyze only the newcomer against the current parser snapshot, then register its initialized state. Never replay earlier edits into a new handle. Remove the optional cache, duplicate accepted field, revision memoization and public evaluate/last_state methods. State reads are untracked, constant-time and never run user analysis.
4. **Recommended ADR amendment before implementing the update loop.** Incr fires on-change listeners during batch commit (`vendor/incr/incr/cells/internal/kernel/batch.mbt`, lines 77–104). Waiting until after batch return makes the new parser revision visible with old models. After parsing succeeds, record the edit or restart the log. Compute the next states in attachment order from the returned parser snapshot. Stage per-handle publication until all analyzers finish so sibling state reads see the prior completed observations. Publish the states, then batch-set the snapshot input once. Analyzers use the candidate snapshot, since derived views can still show the previous revision. Keep arbitrary analysis outside the batch. Test this observer contract and reflect the order explicitly in the ADR. An outer caller-owned batch defers input commit and may roll it back independently of the parser. Document that parser updates must be outside rollback-capable outer batches. Do not imply that Incr can roll back parser state.
5. Remove only the target on detach and freeze its last state. Repeated detach outside settlement is harmless. Stop and clear history only when the registry empties. Restart at the then-current revision upon reattachment. Replacement while active clears evidence without clearing a retained acceptance. Keep reporting Lost across later edits until a new acceptance establishes a usable baseline.
6. Replace all explicit evaluation and optional cache reads in the fixtures and examples with state reads. Keep graph notifications after successful parser calls.

Add tests in `reactive_test.mbt` using the existing word language and no projection dependency.

- [x] Count one initial analysis and one per successful update, including an empty ChangeSet and identical replacement. Repeated reads add zero. A source mismatch changes nothing and a subsequent valid edit succeeds. — test "LastGood analyzes once on attach and once per edit, never on reads".
- [x] Apply 300 consecutive accepted, distinguishable edits without intermediate state reads. Capture every candidate. Assert exactly 301 calls, initial Recorded empty, and each subsequent Recorded singleton equal to the actual edit and replayable from the immediately preceding acceptance. Check final state once. The direct first-to-last query is Lost while the retained 256-step suffix is Recorded. — test "LastGood keeps recorded edits across more than 256 accepted edits without reads".
- [x] Check two heterogeneous analyzers with independent verdicts and order. Attach B while A has pending rejections. B starts empty, A retains full evidence and does not rerun. Test a rejected replacement, another rejection, recovery still seeing Lost and the following recorded edit. — test "LastGood handles settle independently and a newcomer does not reset history".
- [x] Detach a middle handle, then the others, repeat detach, check frozen accepted and rejected states, and verify no callbacks or retained nonempty ranges after the final detach. Edit and replace while empty, reattach and check that only new history is available. — test "LastGood::detach freezes state and the last detach stops recording".
- [x] Use separate expected-panic tests for valid nested apply, replace, attach, self-detach and sibling detach. Cover initial registration and later settlement, including an Incr listener reentering publication. Avoid incidental unwrap failures or infinitely recursive fixtures. Include positive controls for read-only observation and mutation of an independent parser. — seven `panic …` tests; with the guard disabled all seven fail ("panic is expected", 13/20 passed), with it 20/20 pass; positive control "LastGood analyzers may read their parser and edit an independent one".
- [x] Check a runtime listener sees matching snapshot and completed states, including rejection. Test sibling reads during analysis and distinct edits inside a successfully committed outer batch using candidate snapshots. Check derived views after the outer commit. — test "LastGood state is complete before reactive listeners run".
- [x] Run the common gate and inspect the final reactive interface. No manual settlement API survives. — `0a10a5d4`: gate green, 107/107; `.mbti` diff removes `evaluate`/`last_state`, adds `state`/`detach`.

## 4. Reduce the projection surface

**Files** — `core/loom/projection/{projection.mbt,projection_test.mbt,semantic_watch_identity_test.mbt,pkg.generated.mbti}` and the two example attachment files.

Keep the defensive constructor for existing identified leaves, fresh allocation through `from_leaves`, read-only leaves and the seeded StringIdPool. Move ordered matching behind `follow_edits` and key-only matching behind `rematch_by_unique_key`. Use the proposed destination label consistently. Preserve sequential range projection, collapse handling, unique exact matches, unique overlaps, ambiguity rejection and source-order allocation. Remove all public advance and realign variants including realign_items. Retain only necessary private helpers. Expand abbreviated locals without unrelated generic churn. Migrate both examples and the fixture with the API change.

Migrate these tests in place, updating names to match the final API.

- “property: realign preserves untouched IDs and allocates collision-free IDs across single and multi-edit ChangeSets” uses a singleton sequence and returned leaves. Keep the seeded pool, generated cases, classifiers and collision checks.
- “property: IdentityBaseline::from_leaves and advance preserve IDs across shifted and cumulative edits” follows each successive baseline. Retain both prefix-shift and append assertions.
- “realign_steps preserves surviving same-key ID and realign rejects ambiguous exact collision” compares three ordered changes against one deliberately composed change passed as a singleton. Assert survivor ID 1 versus fresh ID 2, never deleted ID 0.
- Retain all three advance_by_unique_key regressions covering ambiguous deletion, unique keys moving and one-to-many splits. Add empty edit sequence and original-baseline immutability checks.
- Keep “SemanticWatch keeps a surviving word's ID through ordered rejected steps” and “SemanticWatch never gives a deleted word's ID away when history is unavailable” under projection. Retain the actual parser and both expected ID sequences.

- [x] Run the common gate. Check projection exports and confirm consumer-owned mapping by index can recover stable items from the returned leaves. — `75b6de2f`: gate green, 108/108; examples pair `baseline.leaves[i]` with items by index.

## 5. Simplify the example facades and test their behavior

**Files** — `examples/json-settings/{settings_attachment.mbt,settings_attachment_test.mbt,settings_attachment_wbtest.mbt,README.mbt.md}` and `examples/graph-dsl/{attachment.mbt,graph_dsl_test.mbt,attachment_observer_test.mbt,README.mbt.md}`.

Name each analyzer for its domain. Eliminate redundant forwarding helpers and caches. Use the state accessor for last-good fallback. Preserve parser versus projection blocking, immutable documents, copied graph diagnostics, candidate-local allocation and unique-name recovery. Keep graph dispose's existing listener cleanup semantics. Detaching its private handle while allowing subsequent edits would silently freeze the facade. Remove the nonexistent SettingsAttachment.dispose signature from its README. Explain ownership and eager timing in both examples.

Retain JSON tests for malformed and projection-invalid input, duplicate keys, initial failure, shifted suffixes, baseline holes, adjacent recovery, wholesale replacement and overflow. Preserve “projection rejection preserves accepted baseline behavior” and “failed candidate does not consume ids from accepted baseline”. Keep graph identity, lowering, rejection and all observer tests including self-unsubscribe and disposal. Add listener assertions for already-settled current and blocked states, exactly one notification on each successful edit and none on mismatch. Exercise recovery with no intervening facade read.

- [x] Run the common gate. Confirm public example interfaces remain stable and README signatures match generated interfaces. — `e8fc9ef9`: gate green, 110/110; example `.mbti` unchanged; README no longer lists the nonexistent `dispose`.

## 6. Publish one migration path and accept the decision

**Files** — `docs/api/{loom-api-specification,choosing-a-parser,last-good-semantic-attachment,projection-guide,authoring-only-integration,imperative-api-contract}.md`, `docs/architecture/overview.md`, `core/loom/README.mbt.md`, `skills/loom/SKILL.md`, `CHANGELOG.md`, `docs/README.md` and both ADRs.

Update reference signatures and worked examples including specification section 7.4. Explain the candidate snapshot, tracked versus plain reads, lifetime, fatal reentrancy, publication order, outer batch limitation and exact history boundary. Document same-parser provenance even with identical source IDs. Explain how to map items to spans and pair returned IDs by index. A singleton composed change remains representable and loses provenance. Teach fresh IDs for classification keys and unique-key rematching only for semantic identity.

Rewrite both #1045 Unreleased bullets at lines 9–24 in place, covering the original transition away from composed edits, final names, loss policy, source guard and migration. Preserve unrelated entries. Update the December ADR to Accepted after validation. Cross-link the September ADR as amended for callback timing, lifecycle and evidence, preserving the historical account. Update index entries for both decisions and the guide, including the stale retry description. Follow `docs/development/agent-docs-protocol.md`. This public contract change requires the amended ADR. No repository plan is being archived.

- [x] Search live guidance, code, generated interfaces and tests for removed methods, old variants and caller-driven settlement. Keep historical mentions only where they explain migration or prior decisions. — grep over `docs/api`, `docs/architecture`, `skills`, `core`, `examples` finds no live use; remaining mentions are in the two ADRs and the CHANGELOG migration entry.
- [x] Cross-check examples against compiled consumers. Run the common gate again with zero warnings. Confirm that only intended public interfaces changed, documentation links resolve and the changelog describes one final API. — final gate (`check --deny-warn`, wasm-gc/js tests, `check-deps`, `check-docs`, ratchet, rc1 `fmt --check`) green on the docs commit.
