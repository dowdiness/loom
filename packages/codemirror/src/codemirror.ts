import {
  Language,
  LanguageSupport,
  ParseContext,
  defineLanguageFacet,
  languageDataProp,
} from "@codemirror/language";
import {
  type EditorState,
  type Extension,
  Prec,
  StateField,
  type Text,
  type Transaction,
} from "@codemirror/state";
import {
  type Input,
  type NodePropSource,
  type NodeSet,
  type PartialParse,
  Parser,
  type Tree,
  type TreeFragment,
} from "@lezer/common";
import {
  type TreeExportSpecJson,
  buildNodeSet,
  buildTreeFromFlatSlice,
} from "./lezer.js";
import {
  LoomBridgeError,
  type LoomDiagnostic,
  type LoomSession,
} from "./protocol.js";

function isHighSurrogate(code: number): boolean {
  return code >= 0xd800 && code <= 0xdbff;
}

function isLowSurrogate(code: number): boolean {
  return code >= 0xdc00 && code <= 0xdfff;
}

function splitsSurrogatePair(doc: Text, pos: number): boolean {
  if (pos <= 0 || pos >= doc.length) return false;
  const pair = doc.sliceString(pos - 1, pos + 1);
  return (
    pair.length === 2 &&
    isHighSurrogate(pair.charCodeAt(0)) &&
    isLowSurrogate(pair.charCodeAt(1))
  );
}

function hasUnpairedSurrogate(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (isHighSurrogate(code)) {
      if (i + 1 >= text.length || !isLowSurrogate(text.charCodeAt(i + 1))) {
        return true;
      }
      i++;
    } else if (isLowSurrogate(code)) {
      return true;
    }
  }
  return false;
}

/**
 * Normalize CodeMirror's `tr.changes` to UTF-16 scalar-value boundaries so
 * edits that modify only one half of a surrogate pair (e.g. `"😀"` -> `"😁"`
 * by replacing the low surrogate) expand to the enclosing pair and stay on
 * Loom's incremental `applyEdits` path.
 *
 * Returns `null` only if the resulting text still contains an unpaired
 * surrogate (ill-formed UTF-16 in `tr.newDoc`), in which case the caller
 * synchronizes via `replaceSource`.
 */
function collectScalarAlignedEdits(
  tr: Transaction,
): { starts: number[]; ends: number[]; texts: string[] } | null {
  const oldDoc = tr.startState.doc;
  const newDoc = tr.newDoc;
  const ranges: { fromA: number; toA: number; fromB: number; toB: number }[] = [];

  tr.changes.iterChanges((fromA, toA, fromB, toB) => {
    if (splitsSurrogatePair(oldDoc, fromA) || splitsSurrogatePair(newDoc, fromB)) {
      if (fromA > 0 && fromB > 0) {
        fromA -= 1;
        fromB -= 1;
      }
    }
    if (splitsSurrogatePair(oldDoc, toA) || splitsSurrogatePair(newDoc, toB)) {
      if (toA < oldDoc.length && toB < newDoc.length) {
        toA += 1;
        toB += 1;
      }
    }
    const prev = ranges.length > 0 ? ranges[ranges.length - 1] : undefined;
    if (prev && fromA <= prev.toA) {
      if (toA > prev.toA) prev.toA = toA;
      if (toB > prev.toB) prev.toB = toB;
    } else {
      ranges.push({ fromA, toA, fromB, toB });
    }
  });

  const starts: number[] = [];
  const ends: number[] = [];
  const texts: string[] = [];
  for (const r of ranges) {
    const text = newDoc.sliceString(r.fromB, r.toB);
    if (hasUnpairedSurrogate(text)) {
      return null;
    }
    starts.push(r.fromA);
    ends.push(r.toA);
    texts.push(text);
  }
  return { starts, ends, texts };
}

export interface LoomLanguageConfig {
  /** Human-readable language name registered on CodeMirror's `Language`. */
  readonly name: string;
  /** `TreeExportSpec::to_json()` payload (JSON string or pre-parsed object). */
  readonly specJson: string | TreeExportSpecJson;
  /**
   * Factory creating an isolated `LoomSession` per `EditorState` instance.
   * Passing a factory rather than a singleton guarantees multi-editor safety.
   */
  readonly createSession: (initialSource: string) => LoomSession;
  /** Additional Lezer `NodePropSource`s (`styleTags`, `foldNodeProp.add`, etc.). */
  readonly props?: readonly NodePropSource[];
  /** CodeMirror language data (e.g. `{ commentTokens: { line: "//" } }`). */
  readonly languageData?: Record<string, unknown>;
  /** Extra CodeMirror extensions bundled into `LanguageSupport`. */
  readonly extensions?: readonly Extension[];
}

interface SessionHolder {
  readonly session: LoomSession;
  /**
   * Mutable pointer to the `Text` currently reflected in `session`.
   * Stored on the holder (not solely on the immutable `StateField` snapshot) so
   * branching two transactions from the same base `EditorState` is detected in
   * O(1) via `holder.lastSyncedDoc === tr.startState.doc`.
   */
  lastSyncedDoc: Text;
}

interface LoomSyncState {
  readonly holder: SessionHolder;
  readonly doc: Text;
  readonly tree: Tree;
  readonly diagnostics: readonly LoomDiagnostic[];
}

export interface LoomLanguageHandle {
  readonly language: Language;
  readonly support: LanguageSupport;
  readonly nodeSet: NodeSet;
  /**
   * Read the Loom diagnostics for `state` without re-parsing.
   * Throws `LoomBridgeError("MISSING_SYNC_STATE")` if this language is not
   * installed on `state`.
   */
  diagnostics(state: EditorState): readonly LoomDiagnostic[];
}

/**
 * Create a CodeMirror 6 `Language` and `LanguageSupport` backed by a Loom
 * incremental `LoomSession`.
 *
 * Architecture:
 * - A `Prec.high` `StateField` owns a per-`EditorState` `LoomSession`, applies
 *   scalar-aligned incremental `tr.changes` on linear edits (`O(1)` `Text`
 *   identity check) or `replaceSource` on non-linear state branches, and builds
 *   the immutable Lezer `Tree` synchronously via `FlatTreeCursor`.
 * - The `Parser` reads the immutable snapshot directly via CM6's public
 *   `ParseContext.get()?.state.field(syncField, false)` — zero mutable closure
 *   cache, zero double-parse on `EditorState.create()`, and zero private CM6
 *   field access.
 */
export function createLoomLanguage(config: LoomLanguageConfig): LoomLanguageHandle {
  const dataFacet = defineLanguageFacet(config.languageData);
  const nodeSet = buildNodeSet(config.specJson, {
    props: config.props,
    topProps: [[languageDataProp, dataFacet]],
  });

  const syncField = StateField.define<LoomSyncState>({
    create(state) {
      const session = config.createSession(state.doc.toString());
      const tree = buildTreeFromFlatSlice(session.exportTree(), nodeSet);
      return {
        holder: { session, lastSyncedDoc: state.doc },
        doc: state.doc,
        tree,
        diagnostics: session.diagnostics(),
      };
    },
    update(prev, tr) {
      if (!tr.docChanged) {
        return prev;
      }
      const { holder } = prev;
      if (holder.lastSyncedDoc === tr.startState.doc) {
        const edits = collectScalarAlignedEdits(tr);
        if (edits !== null) {
          holder.session.applyEdits(edits.starts, edits.ends, edits.texts);
        } else {
          holder.session.replaceSource(tr.newDoc.toString());
        }
      } else {
        holder.session.replaceSource(tr.newDoc.toString());
      }
      holder.lastSyncedDoc = tr.newDoc;
      const tree = buildTreeFromFlatSlice(holder.session.exportTree(), nodeSet);
      return {
        holder,
        doc: tr.newDoc,
        tree,
        diagnostics: holder.session.diagnostics(),
      };
    },
  });

  class LoomSyncedParser extends Parser {
    override createParse(
      input: Input,
      _fragments: readonly TreeFragment[],
      ranges: readonly { from: number; to: number }[],
    ): PartialParse {
      const cx = ParseContext.get();
      if (!cx) {
        throw new LoomBridgeError(
          "MISSING_PARSE_CONTEXT",
          `LoomSyncedParser("${config.name}") must be invoked through CodeMirror's Language state (ParseContext.get() returned null). Use LoomLezerParser for standalone @lezer/common parsing.`,
        );
      }
      if (
        ranges.length !== 1 ||
        ranges[0]!.from !== 0 ||
        ranges[0]!.to !== input.length
      ) {
        throw new LoomBridgeError(
          "UNSUPPORTED_PARSE_RANGES",
          `LoomSyncedParser("${config.name}") only supports full-document ranges [0, ${input.length}]; use LoomLezerParser for sub-range or parseMixed embedding`,
        );
      }
      const snap = cx.state.field(syncField, false);
      if (!snap) {
        throw new LoomBridgeError(
          "MISSING_SYNC_STATE",
          `Loom sync StateField is missing from EditorState for language "${config.name}". Install the LanguageSupport returned by createLoomLanguage().`,
        );
      }
      if (snap.doc !== cx.state.doc || snap.tree.length !== input.length) {
        throw new LoomBridgeError(
          "STALE_SYNC_STATE",
          `Loom sync StateField is out of sync with EditorState for language "${config.name}" (synced=${snap.tree.length}, input=${input.length}).`,
        );
      }

      const { tree } = snap;
      return {
        parsedPos: tree.length,
        stoppedAt: null,
        stopAt() {
          // Intentionally a no-op: the full document tree is already built
          // synchronously, so recording InitViewport (3000) would falsely cause
          // syntaxTreeAvailable(state) to return false on documents > 3000 chars.
        },
        advance() {
          return tree;
        },
      };
    }
  }

  const language = new Language(
    dataFacet,
    new LoomSyncedParser(),
    [Prec.high(syncField)],
    config.name,
  );
  const support = new LanguageSupport(language, config.extensions ?? []);

  return {
    language,
    support,
    nodeSet,
    diagnostics(state: EditorState): readonly LoomDiagnostic[] {
      const snap = state.field(syncField, false);
      if (!snap) {
        throw new LoomBridgeError(
          "MISSING_SYNC_STATE",
          `Loom sync StateField is missing from EditorState for language "${config.name}".`,
        );
      }
      return snap.diagnostics;
    },
  };
}
