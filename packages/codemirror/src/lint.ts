import { type Action, type Diagnostic as CM6Diagnostic, linter } from "@codemirror/lint";
import type { Extension } from "@codemirror/state";
import type { LoomLanguageHandle } from "./codemirror.js";
import {
  LoomBridgeError,
  type LoomDiagnostic,
  type LoomDiagnosticLabel,
  type LoomSeverity,
} from "./protocol.js";

/**
 * How `mapDiagnosticsToCM6` handles Loom diagnostics that carry no span labels.
 *
 * - `"throw"` (default): throw `LoomBridgeError("UNLOCATED_DIAGNOSTIC")` — never
 *   silently fabricate `(0, 0)` spans.
 * - `"skip"`: omit unlocated diagnostics from the CodeMirror lint list.
 * - `"callback"`: forward to `onUnlocated` instead of fabricating a span.
 */
export type UnlocatedDiagnosticPolicy = "throw" | "skip" | "callback";

export interface LoomLinterOptions {
  readonly unlocatedPolicy?: UnlocatedDiagnosticPolicy;
  readonly onUnlocated?: (diagnostic: LoomDiagnostic) => void;
  /** Debounce delay passed to CodeMirror's `linter()` (default: 250 ms). */
  readonly delay?: number;
}

function mapSeverity(severity: LoomSeverity): CM6Diagnostic["severity"] {
  // CodeMirror 6 supports "hint" | "info" | "warning" | "error"
  return severity;
}

function pickPrimaryLabel(
  labels: readonly LoomDiagnosticLabel[],
): LoomDiagnosticLabel | undefined {
  for (const label of labels) {
    if (label.style === "primary") return label;
  }
  return labels[0];
}

function formatMessage(diag: LoomDiagnostic, primary: LoomDiagnosticLabel): string {
  const parts: string[] = [diag.message];
  if (primary.message && primary.message !== diag.message) {
    parts.push(primary.message);
  }
  if (diag.notes && diag.notes.length > 0) {
    for (const note of diag.notes) {
      parts.push(`note: ${note}`);
    }
  }
  return parts.join("\n");
}

function mapFixesToActions(
  diag: LoomDiagnostic,
  docLength: number,
): Action[] | undefined {
  if (!diag.fixes || diag.fixes.length === 0) return undefined;
  const actions: Action[] = [];
  for (const fix of diag.fixes) {
    for (const edit of fix.edits) {
      if (edit.from > edit.to || edit.to > docLength) {
        throw new LoomBridgeError(
          "INVALID_DIAGNOSTIC_SPAN",
          `DiagnosticFix "${fix.title}" edit [${edit.from}, ${edit.to}] is out of bounds for document length ${docLength}`,
        );
      }
    }
    actions.push({
      name: fix.title,
      apply(view) {
        view.dispatch({
          changes: fix.edits.map((e) => ({
            from: e.from,
            to: e.to,
            insert: e.replacement,
          })),
        });
      },
    });
  }
  return actions;
}

/**
 * Convert Loom diagnostics into CodeMirror 6 `@codemirror/lint` diagnostics.
 *
 * Strictly validates UTF-16 span bounds and refuses to silently fabricate
 * `(0, 0)` spans for label-less diagnostics.
 */
export function mapDiagnosticsToCM6(
  diagnostics: readonly LoomDiagnostic[],
  docLength: number,
  options: Pick<LoomLinterOptions, "unlocatedPolicy" | "onUnlocated"> = {},
): CM6Diagnostic[] {
  const policy = options.unlocatedPolicy ?? "throw";
  const result: CM6Diagnostic[] = [];

  for (const diag of diagnostics) {
    const primary = pickPrimaryLabel(diag.labels);
    if (!primary) {
      if (policy === "throw") {
        throw new LoomBridgeError(
          "UNLOCATED_DIAGNOSTIC",
          `Diagnostic "${diag.message}" has no span labels; configure unlocatedPolicy ("skip" or "callback") to handle document-level diagnostics explicitly`,
        );
      }
      if (policy === "callback") {
        options.onUnlocated?.(diag);
      }
      continue;
    }

    if (primary.from > primary.to || primary.to > docLength) {
      throw new LoomBridgeError(
        "INVALID_DIAGNOSTIC_SPAN",
        `Diagnostic "${diag.message}" span [${primary.from}, ${primary.to}] is out of bounds for document length ${docLength}`,
      );
    }

    const actions = mapFixesToActions(diag, docLength);
    const source =
      diag.origin && diag.code
        ? `${diag.origin}(${diag.code})`
        : (diag.origin ?? diag.code);

    result.push({
      from: primary.from,
      to: primary.to,
      severity: mapSeverity(diag.severity),
      message: formatMessage(diag, primary),
      ...(source !== undefined ? { source } : {}),
      ...(actions !== undefined ? { actions } : {}),
    });
  }

  return result;
}

/**
 * Create a CodeMirror 6 `linter()` extension backed by the diagnostics already
 * captured in `handle`'s `StateField` (zero double-parsing).
 */
export function createLoomLinter(
  handle: LoomLanguageHandle,
  options: LoomLinterOptions = {},
): Extension {
  return linter(
    (view) =>
      mapDiagnosticsToCM6(
        handle.diagnostics(view.state),
        view.state.doc.length,
        options,
      ),
    options.delay !== undefined ? { delay: options.delay } : undefined,
  );
}
