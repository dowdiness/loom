# ADR: Document-Wide Definitions in the Parser (`Definitions`, `is_defined`)

**Date:** 2026-12-29
**Status:** Accepted
**Issue / PR:** #1080, #1143

## Context

Some text can only be parsed when it is known which names the document
defines. In Markdown, `[a][b]` is one link, a link after literal text, or plain
text, depending on whether `[b]: ...` exists anywhere, even further down. The
choice also decides how all brackets around it pair up.

The Markdown parser therefore guesses the pairs, and lowering corrects the
guess once it knows the definitions. That has two costs:

- Lowering cannot repair what the parser built on a wrong guess, so the output
  differs from CommonMark (#1080), and every reader of the CST, such as syntax
  highlighting, sees links that are not links.
- Turning a wrong guess back into text means lowering its content a second time,
  which doubles at each nesting level (#1143).

Three prototypes were compared on 80,000 random documents against
commonmark.js. Deciding links in lowering left mismatches that the parser had
caused. Deciding them in the parser, with the definitions known, had the fewest
and was the only one that also gave a correct CST.

## Decision

1. A language may carry `Definitions(names~, may_occur?)`. `names` reads the
   defined names from a finished CST. `may_occur` is a quick test of the source;
   where it is false, the document defines nothing.
2. The parser asks `ctx.is_defined(name)`.
3. **A full parse runs the parser twice**: first to collect the names, then with
   them. During the first run `ctx.collecting_definitions()` is true, and the
   grammar may skip the structure of text that cannot contain a definition. The
   first run is left out when `may_occur` is false.
4. **An incremental parse runs with the names of the previous revision.** Only
   if the result defines other names does it run again, reusing the tree it just
   built.
5. **Every node records which names were asked for inside it, whatever the
   answer was.** In the second run, a node is reused only if none of them
   appeared or went away. A rolled-back `try_parse` leaves its questions to the
   enclosing node. The record is a 32-bit set with one bit per name, combined
   upwards like `lookahead_len`.
6. The grammar guarantees that **whether something is a definition never depends
   on an answer of `is_defined`**. Otherwise the names could change with every
   run.

## Rationale

- **Names from the CST, not reported by the parser.** A `ctx.define(name)` call
  would need its own bookkeeping for reused and rolled-back nodes. The CST
  already says which definitions exist, and reading them from it uses the same
  function after both runs.
- **A bit set per node, neither one flag nor the names.** With a flag, changing
  any definition would parse every paragraph with a bracket again. A list of
  names per node needs a search of the whole subtree for every reuse decision,
  which overflowed the stack on long `wrap` chains, and extra steps to keep the
  names of rolled-back and short nodes. Names that share a bit only cause a node
  to be parsed again without need.
- **A question to the context, not a field in the state `S`.** Grammars replace
  `S` for nested regions, so each replacement would have to carry the flag along,
  and forgetting it would go unnoticed.
- **Not a general two-phase parser.** The names are a set of strings. Nothing
  else about a definition, such as a link's target, reaches the parser.

## Consequences

- A CST is no longer a function of the text of its own region: editing a
  definition can change nodes anywhere in the document. `parse_slice` sees only
  the definitions inside the slice.
- `names` reads the tree after every edit unless `may_occur` is false, so it
  should skip nodes that cannot contain a definition.
- When an edit changes the names, `ParseSnapshot.reuse_count` is the smaller
  count of the two runs, an estimate.
- Languages without `Definitions` run the parser once, as before.
- A grammar that breaks the guarantee in 6 gives incremental trees that differ
  from full ones. `@testing.assert_changes_match_full_parse` finds this only if
  the test edits definitions.
