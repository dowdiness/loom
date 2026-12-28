import {
  type BufferCursor,
  type Input,
  NodeProp,
  type NodePropSource,
  NodeSet,
  NodeType,
  type PartialParse,
  Parser,
  Tree,
  type TreeFragment,
} from "@lezer/common";
import { type FlatTreeSlice, LoomBridgeError } from "./protocol.js";

const MAX_LEZER_NODE_ID = 65535;

export interface SpecNode {
  readonly id: number;
  readonly name: string;
  readonly top?: boolean;
  readonly error?: boolean;
  readonly openedBy?: readonly string[];
  readonly closedBy?: readonly string[];
}

export interface TreeExportSpecJson {
  readonly topId: number;
  readonly nodes: readonly SpecNode[];
}

export interface BuildNodeSetOptions {
  /** Additional `NodePropSource`s such as `styleTags(...)` and `foldNodeProp.add(...)`. */
  readonly props?: readonly NodePropSource[];
  /** Extra `[NodeProp, value]` tuples attached directly to the top `NodeType`. */
  readonly topProps?: readonly [NodeProp<unknown>, unknown][];
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function validateStringArray(
  value: unknown,
  field: string,
  nodeName: string,
): readonly string[] | undefined {
  if (value === undefined) return undefined;
  if (!Array.isArray(value) || !value.every((v) => typeof v === "string" && v.length > 0)) {
    throw new LoomBridgeError(
      "INVALID_SPEC_JSON",
      `Node "${nodeName}".${field} must be an array of non-empty strings`,
    );
  }
  return value;
}

/**
 * Parse and strictly validate a `TreeExportSpec::to_json()` payload.
 *
 * Enforces:
 * - `nodes` is non-empty with contiguous 1-based IDs `1..=N` (`N <= 65535`)
 * - unique non-empty node names
 * - `topId` matches an existing node marked `top: true`
 * - every `openedBy` / `closedBy` target refers to a declared node name
 */
export function validateSpec(raw: string | TreeExportSpecJson): TreeExportSpecJson {
  let parsed: unknown;
  if (typeof raw === "string") {
    try {
      parsed = JSON.parse(raw);
    } catch (err) {
      throw new LoomBridgeError(
        "INVALID_SPEC_JSON",
        `Failed to parse TreeExportSpec JSON: ${err instanceof Error ? err.message : String(err)}`,
      );
    }
  } else {
    parsed = raw;
  }

  if (!isRecord(parsed)) {
    throw new LoomBridgeError("INVALID_SPEC_JSON", "TreeExportSpec must be a JSON object");
  }

  const topId = parsed.topId;
  if (
    typeof topId !== "number" ||
    !Number.isInteger(topId) ||
    topId < 1 ||
    topId > MAX_LEZER_NODE_ID
  ) {
    throw new LoomBridgeError(
      "INVALID_SPEC_JSON",
      `TreeExportSpec.topId must be an integer in 1..${MAX_LEZER_NODE_ID}, got ${String(topId)}`,
    );
  }

  const rawNodes = parsed.nodes;
  if (!Array.isArray(rawNodes) || rawNodes.length === 0) {
    throw new LoomBridgeError(
      "INVALID_SPEC_JSON",
      "TreeExportSpec.nodes must be a non-empty array",
    );
  }
  if (rawNodes.length > MAX_LEZER_NODE_ID) {
    throw new LoomBridgeError(
      "INVALID_SPEC_JSON",
      `TreeExportSpec.nodes length (${rawNodes.length}) exceeds Lezer 16-bit limit (${MAX_LEZER_NODE_ID})`,
    );
  }

  const nodes: SpecNode[] = [];
  const names = new Set<string>();
  let topNodeFound = false;

  for (let i = 0; i < rawNodes.length; i++) {
    const entry = rawNodes[i];
    if (!isRecord(entry)) {
      throw new LoomBridgeError("INVALID_SPEC_JSON", `nodes[${i}] must be an object`);
    }
    const expectedId = i + 1;
    if (entry.id !== expectedId) {
      throw new LoomBridgeError(
        "INVALID_SPEC_JSON",
        `nodes[${i}].id must be contiguous 1-based ID ${expectedId}, got ${String(entry.id)}`,
      );
    }
    if (typeof entry.name !== "string" || entry.name.length === 0) {
      throw new LoomBridgeError(
        "INVALID_SPEC_JSON",
        `nodes[${i}].name must be a non-empty string`,
      );
    }
    if (names.has(entry.name)) {
      throw new LoomBridgeError(
        "INVALID_SPEC_JSON",
        `Duplicate node name "${entry.name}" in TreeExportSpec`,
      );
    }
    names.add(entry.name);

    if (entry.top !== undefined && typeof entry.top !== "boolean") {
      throw new LoomBridgeError(
        "INVALID_SPEC_JSON",
        `Node "${entry.name}".top must be a boolean when present`,
      );
    }
    if (entry.error !== undefined && typeof entry.error !== "boolean") {
      throw new LoomBridgeError(
        "INVALID_SPEC_JSON",
        `Node "${entry.name}".error must be a boolean when present`,
      );
    }

    const openedBy = validateStringArray(entry.openedBy, "openedBy", entry.name);
    const closedBy = validateStringArray(entry.closedBy, "closedBy", entry.name);

    if (entry.id === topId) {
      if (entry.top !== true) {
        throw new LoomBridgeError(
          "INVALID_SPEC_JSON",
          `Node "${entry.name}" (id=${topId}) matches topId but is not marked top: true`,
        );
      }
      topNodeFound = true;
    }

    nodes.push({
      id: entry.id,
      name: entry.name,
      ...(entry.top ? { top: true } : {}),
      ...(entry.error ? { error: true } : {}),
      ...(openedBy ? { openedBy } : {}),
      ...(closedBy ? { closedBy } : {}),
    });
  }

  if (!topNodeFound) {
    throw new LoomBridgeError(
      "INVALID_SPEC_JSON",
      `topId ${topId} does not correspond to any entry in TreeExportSpec.nodes`,
    );
  }

  for (const node of nodes) {
    if (node.openedBy) {
      for (const target of node.openedBy) {
        if (!names.has(target)) {
          throw new LoomBridgeError(
            "INVALID_SPEC_JSON",
            `Node "${node.name}".openedBy references unknown node "${target}"`,
          );
        }
      }
    }
    if (node.closedBy) {
      for (const target of node.closedBy) {
        if (!names.has(target)) {
          throw new LoomBridgeError(
            "INVALID_SPEC_JSON",
            `Node "${node.name}".closedBy references unknown node "${target}"`,
          );
        }
      }
    }
  }

  return { topId, nodes };
}

/**
 * Construct a `@lezer/common` `NodeSet` from a validated `TreeExportSpec::to_json()`.
 *
 * Reserves ID `0` for `NodeType.none` and attaches `NodeProp.openedBy` /
 * `NodeProp.closedBy` as `[NodeProp, value]` tuples on each bracket `NodeType`.
 */
export function buildNodeSet(
  rawSpec: string | TreeExportSpecJson,
  options: BuildNodeSetOptions = {},
): NodeSet {
  const spec = validateSpec(rawSpec);
  const types: NodeType[] = [NodeType.none];

  for (const node of spec.nodes) {
    const props: [NodeProp<any>, any][] = [];
    if (node.openedBy && node.openedBy.length > 0) {
      props.push([NodeProp.openedBy, node.openedBy]);
    }
    if (node.closedBy && node.closedBy.length > 0) {
      props.push([NodeProp.closedBy, node.closedBy]);
    }
    if (node.id === spec.topId && options.topProps) {
      for (const pair of options.topProps) {
        props.push(pair);
      }
    }
    types.push(
      NodeType.define({
        id: node.id,
        name: node.name,
        ...(node.top ? { top: true } : {}),
        ...(node.error ? { error: true } : {}),
        ...(props.length > 0 ? { props } : {}),
      }),
    );
  }

  const base = new NodeSet(types);
  return options.props && options.props.length > 0 ? base.extend(...options.props) : base;
}

/**
 * Zero-copy `@lezer/common` `BufferCursor` over a post-order flat tree buffer.
 *
 * Works identically for JS `number[]` and `Int32Array` (note: passing a raw
 * `Int32Array` directly to `Tree.build({ buffer })` is silently ignored by
 * `@lezer/common`'s `Array.isArray(buffer)` check).
 */
export class FlatTreeCursor implements BufferCursor {
  private readonly buffer: readonly number[] | Int32Array;
  pos: number;

  constructor(buffer: readonly number[] | Int32Array, pos = buffer.length) {
    this.buffer = buffer;
    this.pos = pos;
  }

  get id(): number {
    return this.buffer[this.pos - 4]!;
  }

  get start(): number {
    return this.buffer[this.pos - 3]!;
  }

  get end(): number {
    return this.buffer[this.pos - 2]!;
  }

  get size(): number {
    return this.buffer[this.pos - 1]!;
  }

  next(): void {
    this.pos -= 4;
  }

  fork(): BufferCursor {
    return new FlatTreeCursor(this.buffer, this.pos);
  }
}

/**
 * Build an immutable `@lezer/common` `Tree` synchronously from a `FlatTreeSlice`.
 */
export function buildTreeFromFlatSlice(slice: FlatTreeSlice, nodeSet: NodeSet): Tree {
  if (!Number.isInteger(slice.length) || slice.length < 0) {
    throw new LoomBridgeError(
      "INVALID_FLAT_BUFFER",
      `FlatTreeSlice.length must be a non-negative integer, got ${String(slice.length)}`,
    );
  }
  if (slice.buffer.length % 4 !== 0) {
    throw new LoomBridgeError(
      "INVALID_FLAT_BUFFER",
      `FlatTreeSlice.buffer length (${slice.buffer.length}) must be a multiple of 4`,
    );
  }
  if (
    !Number.isInteger(slice.topId) ||
    slice.topId < 1 ||
    slice.topId >= nodeSet.types.length
  ) {
    throw new LoomBridgeError(
      "UNKNOWN_TOP_ID",
      `FlatTreeSlice.topId (${String(slice.topId)}) is not registered in NodeSet (1..${nodeSet.types.length - 1})`,
    );
  }

  return Tree.build({
    buffer: new FlatTreeCursor(slice.buffer, slice.buffer.length),
    nodeSet,
    topID: slice.topId,
    length: slice.length,
  });
}

/**
 * Standalone `@lezer/common` `Parser` backed by a stateless `parseOnce` function.
 *
 * Useful for non-CodeMirror `@lezer/common` consumers (e.g. headless tree
 * inspection, highlighting via `highlightTree`, single-range `parseMixed`
 * embedding, or tests).
 *
 * Honors single-range `ranges` (`[{ from, to }]`) per `@lezer/common`'s
 * `Parser.startParse` contract and throws `LoomBridgeError("UNSUPPORTED_PARSE_RANGES")`
 * on multi-range discontinuous inputs.
 */
export class LoomLezerParser extends Parser {
  readonly nodeSet: NodeSet;
  private readonly parseSource: (source: string) => FlatTreeSlice;

  constructor(nodeSet: NodeSet, parseSource: (source: string) => FlatTreeSlice) {
    super();
    this.nodeSet = nodeSet;
    this.parseSource = parseSource;
  }

  override createParse(
    input: Input,
    _fragments: readonly TreeFragment[],
    ranges: readonly { from: number; to: number }[],
  ): PartialParse {
    if (ranges.length > 1) {
      throw new LoomBridgeError(
        "UNSUPPORTED_PARSE_RANGES",
        `LoomLezerParser does not support multi-range discontinuous parsing (received ${ranges.length} ranges)`,
      );
    }
    const range = ranges.length === 1 ? ranges[0]! : { from: 0, to: 0 };
    if (
      !Number.isInteger(range.from) ||
      !Number.isInteger(range.to) ||
      range.from < 0 ||
      range.from > range.to ||
      range.to > input.length
    ) {
      throw new LoomBridgeError(
        "UNSUPPORTED_PARSE_RANGES",
        `Invalid parse range [${range.from}, ${range.to}] for input length ${input.length}`,
      );
    }

    const expectedLength = range.to - range.from;
    const source = input.read(range.from, range.to);
    const slice = this.parseSource(source);
    if (slice.length !== expectedLength) {
      throw new LoomBridgeError(
        "INVALID_FLAT_BUFFER",
        `FlatTreeSlice length ${slice.length} does not match expected range length ${expectedLength} for [${range.from}, ${range.to}]`,
      );
    }
    const tree = buildTreeFromFlatSlice(slice, this.nodeSet);
    return {
      parsedPos: range.to,
      stoppedAt: null,
      stopAt() {
        // Complete synchronous parse: leaving stoppedAt as null ensures
        // callers never mistake the finished tree for a viewport-truncated one.
      },
      advance() {
        return tree;
      },
    };
  }
}
