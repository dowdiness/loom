export type LoomBridgeErrorCode =
  | "INVALID_SPEC_JSON"
  | "INVALID_FLAT_BUFFER"
  | "UNKNOWN_TOP_ID"
  | "INVALID_DIAGNOSTICS_JSON"
  | "UNLOCATED_DIAGNOSTIC"
  | "INVALID_DIAGNOSTIC_SPAN"
  | "MISSING_PARSE_CONTEXT"
  | "MISSING_SYNC_STATE"
  | "STALE_SYNC_STATE";

/**
 * Explicit error raised by `@dowdiness/loom-codemirror` when a protocol
 * invariant is violated. The bridge never falls back to `Tree.empty` or
 * fabricated `(0, 0)` diagnostic spans.
 */
export class LoomBridgeError extends Error {
  readonly code: LoomBridgeErrorCode;

  constructor(code: LoomBridgeErrorCode, message: string) {
    super(`[loom-codemirror:${code}] ${message}`);
    this.name = "LoomBridgeError";
    this.code = code;
  }
}

/**
 * Post-order flat tree buffer emitted by Loom's `TreeExportSpec::export_flat_tree_into`.
 *
 * Each node is encoded as 4 signed 32-bit integers `[typeId, start, end, size]`
 * in UTF-16 code units, excluding the root node (provided via `topId` and `length`).
 *
 * `buffer` may be backed by a reused scratch array inside the session and must
 * be consumed synchronously before the next mutating call on the session.
 */
export interface FlatTreeSlice {
  readonly topId: number;
  readonly length: number;
  readonly buffer: readonly number[] | Int32Array;
}

export type LoomSeverity = "error" | "warning" | "info" | "hint";

export interface LoomDiagnosticLabel {
  readonly style: "primary" | "secondary";
  readonly from: number;
  readonly to: number;
  readonly message?: string;
}

export interface LoomDiagnosticEdit {
  readonly from: number;
  readonly to: number;
  readonly replacement: string;
}

export interface LoomDiagnosticFix {
  readonly title: string;
  readonly applicability: "always" | "maybeIncorrect";
  readonly edits: readonly LoomDiagnosticEdit[];
}

export interface LoomDiagnostic {
  readonly origin?: string;
  readonly severity: LoomSeverity;
  readonly code?: string;
  readonly message: string;
  readonly labels: readonly LoomDiagnosticLabel[];
  readonly notes?: readonly string[];
  readonly fixes?: readonly LoomDiagnosticFix[];
}

/**
 * Minimal language-agnostic session contract implemented by a Loom grammar's
 * JS/Wasm FFI boundary.
 *
 * Hot-path methods (`applyEdits`, `replaceSource`, `exportTree`) avoid JSON
 * serialization. Cold-path diagnostics use `diagnosticsJson()`.
 */
export interface LoomSession {
  /**
   * Apply disjoint, strictly ascending UTF-16 edits in old-document coordinates
   * (matching CodeMirror's `ChangeDesc.iterChanges` and Loom's
   * `ChangeSet::without_source`).
   */
  applyEdits(
    starts: readonly number[],
    ends: readonly number[],
    texts: readonly string[],
  ): void;

  /** Replace the full document source (used on non-linear state branches). */
  replaceSource(source: string): void;

  /**
   * Export the current CST into a post-order `FlatTreeSlice`.
   * Must throw on `TreeExportError::UnmappedRootKind` rather than returning an
   * empty buffer.
   */
  exportTree(): FlatTreeSlice;

  /**
   * Return the current snapshot's diagnostics serialized as JSON matching
   * `LoomDiagnostic[]`.
   */
  diagnosticsJson(): string;

  /** Optional cleanup hook for handle-backed (e.g. Wasm-GC / Worker) backends. */
  dispose?(): void;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isNonNegativeInt(value: unknown): value is number {
  return typeof value === "number" && Number.isInteger(value) && value >= 0;
}

function parseSeverity(value: unknown, index: number): LoomSeverity {
  if (
    value === "error" ||
    value === "warning" ||
    value === "info" ||
    value === "hint"
  ) {
    return value;
  }
  throw new LoomBridgeError(
    "INVALID_DIAGNOSTICS_JSON",
    `Diagnostic[${index}] has invalid severity: ${String(value)}`,
  );
}

/**
 * Parse and strictly validate the JSON string returned by `LoomSession.diagnosticsJson()`.
 */
export function parseDiagnosticsJson(raw: string): readonly LoomDiagnostic[] {
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch (err) {
    throw new LoomBridgeError(
      "INVALID_DIAGNOSTICS_JSON",
      `Failed to parse diagnostics JSON: ${err instanceof Error ? err.message : String(err)}`,
    );
  }
  if (!Array.isArray(parsed)) {
    throw new LoomBridgeError(
      "INVALID_DIAGNOSTICS_JSON",
      "Diagnostics JSON root must be an array",
    );
  }

  const out: LoomDiagnostic[] = [];
  for (let i = 0; i < parsed.length; i++) {
    const item = parsed[i];
    if (!isRecord(item)) {
      throw new LoomBridgeError(
        "INVALID_DIAGNOSTICS_JSON",
        `Diagnostic[${i}] must be an object`,
      );
    }
    const severity = parseSeverity(item.severity, i);
    if (typeof item.message !== "string") {
      throw new LoomBridgeError(
        "INVALID_DIAGNOSTICS_JSON",
        `Diagnostic[${i}].message must be a string`,
      );
    }
    if (item.origin !== undefined && typeof item.origin !== "string") {
      throw new LoomBridgeError(
        "INVALID_DIAGNOSTICS_JSON",
        `Diagnostic[${i}].origin must be a string when present`,
      );
    }
    if (item.code !== undefined && typeof item.code !== "string") {
      throw new LoomBridgeError(
        "INVALID_DIAGNOSTICS_JSON",
        `Diagnostic[${i}].code must be a string when present`,
      );
    }
    if (!Array.isArray(item.labels)) {
      throw new LoomBridgeError(
        "INVALID_DIAGNOSTICS_JSON",
        `Diagnostic[${i}].labels must be an array`,
      );
    }

    const labels: LoomDiagnosticLabel[] = [];
    for (let j = 0; j < item.labels.length; j++) {
      const label = item.labels[j];
      if (!isRecord(label)) {
        throw new LoomBridgeError(
          "INVALID_DIAGNOSTICS_JSON",
          `Diagnostic[${i}].labels[${j}] must be an object`,
        );
      }
      if (label.style !== "primary" && label.style !== "secondary") {
        throw new LoomBridgeError(
          "INVALID_DIAGNOSTICS_JSON",
          `Diagnostic[${i}].labels[${j}].style must be "primary" or "secondary"`,
        );
      }
      if (!isNonNegativeInt(label.from) || !isNonNegativeInt(label.to)) {
        throw new LoomBridgeError(
          "INVALID_DIAGNOSTICS_JSON",
          `Diagnostic[${i}].labels[${j}] from/to must be non-negative integers`,
        );
      }
      if (label.message !== undefined && typeof label.message !== "string") {
        throw new LoomBridgeError(
          "INVALID_DIAGNOSTICS_JSON",
          `Diagnostic[${i}].labels[${j}].message must be a string when present`,
        );
      }
      labels.push({
        style: label.style,
        from: label.from,
        to: label.to,
        ...(label.message !== undefined ? { message: label.message } : {}),
      });
    }

    let notes: string[] | undefined;
    if (item.notes !== undefined) {
      if (!Array.isArray(item.notes) || !item.notes.every((n) => typeof n === "string")) {
        throw new LoomBridgeError(
          "INVALID_DIAGNOSTICS_JSON",
          `Diagnostic[${i}].notes must be a string array when present`,
        );
      }
      notes = item.notes;
    }

    let fixes: LoomDiagnosticFix[] | undefined;
    if (item.fixes !== undefined) {
      if (!Array.isArray(item.fixes)) {
        throw new LoomBridgeError(
          "INVALID_DIAGNOSTICS_JSON",
          `Diagnostic[${i}].fixes must be an array when present`,
        );
      }
      fixes = [];
      for (let f = 0; f < item.fixes.length; f++) {
        const fix = item.fixes[f];
        if (!isRecord(fix) || typeof fix.title !== "string" || !Array.isArray(fix.edits)) {
          throw new LoomBridgeError(
            "INVALID_DIAGNOSTICS_JSON",
            `Diagnostic[${i}].fixes[${f}] must have string title and edits array`,
          );
        }
        if (fix.applicability !== "always" && fix.applicability !== "maybeIncorrect") {
          throw new LoomBridgeError(
            "INVALID_DIAGNOSTICS_JSON",
            `Diagnostic[${i}].fixes[${f}].applicability must be "always" or "maybeIncorrect"`,
          );
        }
        const edits: LoomDiagnosticEdit[] = [];
        for (let e = 0; e < fix.edits.length; e++) {
          const edit = fix.edits[e];
          if (
            !isRecord(edit) ||
            !isNonNegativeInt(edit.from) ||
            !isNonNegativeInt(edit.to) ||
            typeof edit.replacement !== "string"
          ) {
            throw new LoomBridgeError(
              "INVALID_DIAGNOSTICS_JSON",
              `Diagnostic[${i}].fixes[${f}].edits[${e}] must have non-negative integer from/to and string replacement`,
            );
          }
          edits.push({
            from: edit.from,
            to: edit.to,
            replacement: edit.replacement,
          });
        }
        fixes.push({
          title: fix.title,
          applicability: fix.applicability,
          edits,
        });
      }
    }

    out.push({
      ...(item.origin !== undefined ? { origin: item.origin } : {}),
      severity,
      ...(item.code !== undefined ? { code: item.code } : {}),
      message: item.message,
      labels,
      ...(notes !== undefined ? { notes } : {}),
      ...(fixes !== undefined ? { fixes } : {}),
    });
  }

  return out;
}
