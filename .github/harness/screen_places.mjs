// Leads places in the built screens back to the source, with the source maps that the deploy kept:
//   node screen_places.mjs MAPS < [["index-a.js", 1, 2], ...]    prints [["src/app/page.tsx", 3], null, ...]
// null is a place in a library, or one that is not there.
import { existsSync, readFileSync } from "node:fs";
import { SourceMap } from "node:module";
import { basename, join, posix } from "node:path";

const folder = process.argv[2];
const maps = new Map();
const mapOf = (file) => {
  if (!maps.has(file)) {
    const path = join(folder, `${basename(file)}.map`);
    maps.set(file, existsSync(path) ? new SourceMap(JSON.parse(readFileSync(path, "utf8"))) : undefined);
  }
  return maps.get(file);
};

const found = JSON.parse(readFileSync(0, "utf8")).map(([file, line, column]) => {
  // In a stack, lines and columns start at 1.
  const { originalSource, originalLine } = mapOf(file)?.findEntry(line - 1, column - 1) ?? {};
  // The map says it from where the built file was.
  const source = originalSource && posix.normalize(`dist/assets/${originalSource}`);
  return source?.startsWith("src/") ? [source, originalLine + 1] : null;
});
console.log(JSON.stringify(found));
