import { execSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const exampleDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const repoRoot = path.resolve(exampleDir, "..", "..");
const buildDir = path.join(
  repoRoot,
  "_build/js/release/build/dowdiness/codemirror-json",
);
const distDir = path.join(exampleDir, "dist");

execSync(
  "moon build examples/codemirror-json --target js --release --deny-warn",
  { cwd: repoRoot, stdio: "inherit" },
);

fs.mkdirSync(distDir, { recursive: true });
fs.copyFileSync(
  path.join(buildDir, "codemirror-json.js"),
  path.join(distDir, "codemirror-json.mjs"),
);
fs.copyFileSync(
  path.join(buildDir, "codemirror-json.d.ts"),
  path.join(distDir, "codemirror-json.d.ts"),
);
