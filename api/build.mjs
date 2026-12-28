// Runs after wrangler has built dist/index.js, and puts into it what src/report.ts needs to say where an error happened.
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { SourceMap } from "node:module";

const built = readFileSync("dist/index.js", "utf8");
const map = new SourceMap(JSON.parse(readFileSync("dist/index.js.map", "utf8")));
const files = [];
const places = [];
let last = "";

built.split("\n").forEach((text, line) => {
  for (let column = 0; column < Math.max(text.length, 1); column++) {
    const { originalSource, originalLine } = map.findEntry(line, column);
    const file = originalSource?.match(/^\.\.\/(src\/.+)$/)?.[1];
    const place = file ? `${file}:${originalLine}` : "";
    if (place === last) continue;
    last = place;
    if (file && !files.includes(file)) files.push(file);
    // In a stack, lines and columns start at 1.
    places.push([line + 1, column + 1, ...(file ? [files.indexOf(file), originalLine + 1] : [])]);
  }
});

// The last commit that changed the API. Later ones have the same code.
const commit = execFileSync("git", ["log", "-1", "--format=%H", "--", "."], { encoding: "utf8" }).trim();
const parts = built.split('"__BUILD__"');
if (parts.length !== 2 || files.length === 0 || !commit) throw new Error("dist/index.js is not as expected");
writeFileSync("dist/index.js", parts.join(JSON.stringify(JSON.stringify({ commit, files, places }))));
console.log(`${places.length} places in ${files.length} files, at ${commit}`);
