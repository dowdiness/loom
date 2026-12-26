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
  parseDiagnosticsJson,
} from "./protocol.js";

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
  /**
   * Raw diagnostics JSON captured immediately after each parse so branched
   * `EditorState` snapshots always retain their own diagnostics, while JSON
   * parsing is deferred until `diagnostics(state)` is actually queried.
   */
  readonly rawDiagnosticsJson: string;
  parsedDiagnostics: readonly LoomDiagnostic[] | null;
}

export interface LoomLanguageHandle {
  readonly language: Language;
  readonly support: LanguageSupport;
  readonly nodeSet: NodeSet;
  /**
   * Read the parsed Loom diagnostics for `state` without re-parsing.
   * Throws `LoomBridgeError("MISSING_SYNC_STATE")` if this language is not
   * installed on `state`.
   */
  diagnostics(state: EditorState): readonly LoomDiagnostic[];
  /**
   * Explicitly dispose the underlying `LoomSession` attached to `state` (if the
   * backend implements `dispose()`).
   */
  dispose(state: EditorState): void;
}

/**
 * Create a CodeMirror 6 `Language` and `LanguageSupport` backed by a Loom
 * incremental `LoomSession`.
 *
 * Architecture:
 * - A `Prec.high` `StateField` owns a per-`EditorState` `LoomSession`, applies
 *   incremental `tr.changes` on linear edits (`O(1)` `Text` identity check) or
 *   `replaceSource` on non-linear state branches, and builds the immutable
 *   Lezer `Tree` synchronously via `FlatTreeCursor`.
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
      const rawDiagnosticsJson = session.diagnosticsJson();
      return {
        holder: { session, lastSyncedDoc: state.doc },
        doc: state.doc,
        tree,
        rawDiagnosticsJson,
        parsedDiagnostics: null,
      };
    },
    update(prev, tr) {
      if (!tr.docChanged) {
        return prev;
      }
      const { holder } = prev;
      if (holder.lastSyncedDoc === tr.startState.doc) {
        const starts: number[] = [];
        const ends: number[] = [];
        const texts: string[] = [];
        tr.changes.iterChanges((fromA, toA, _fromB, _toB, inserted) => {
          starts.push(fromA);
          ends.push(toA);
          texts.push(inserted.toString());
        });
        holder.session.applyEdits(starts, ends, texts);
      } else {
        holder.session.replaceSource(tr.newDoc.toString());
      }
      holder.lastSyncedDoc = tr.newDoc;
      const tree = buildTreeFromFlatSlice(holder.session.exportTree(), nodeSet);
      const rawDiagnosticsJson = holder.session.diagnosticsJson();
      return {
        holder,
        doc: tr.newDoc,
        tree,
        rawDiagnosticsJson,
        parsedDiagnostics: null,
      };
    },
  });

  class LoomSyncedParser extends Parser {
    override createParse(
      input: Input,
      _fragments: readonly TreeFragment[],
      _ranges: readonly { from: number; to: number }[],
    ): PartialParse {
      const cx = ParseContext.get();
      if (!cx) {
        throw new LoomBridgeError(
          "MISSING_PARSE_CONTEXT",
          `LoomSyncedParser("${config.name}") must be invoked through CodeMirror's Language state (ParseContext.get() returned null). Use LoomLezerParser for standalone @lezer/common parsing.`,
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
      if (snap.parsedDiagnostics === null) {
        snap.parsedDiagnostics = parseDiagnosticsJson(snap.rawDiagnosticsJson);
      }
      return snap.parsedDiagnostics;
    },
    dispose(state: EditorState): void {
      const snap = state.field(syncField, false);
      snap?.holder.session.dispose?.();
    },
  };
}
