// The tree's bundles (app.js bundlesOf): which plots of a group fold together, and in what order. Run from the repo root.
import { readFileSync } from "fs";
const p0 = "const bundlesOf = (pids, tagsOf) =>", line = readFileSync("room/site/app/app.js", "utf8").split("\n").find(l => l.startsWith(p0)) || (console.error("missing in app.js: " + p0), process.exit(1));
const bundlesOf = new Function(line + "\nreturn bundlesOf;")();
const eq = (a, b) => { if (JSON.stringify(a) !== JSON.stringify(b)) { console.error("got", JSON.stringify(a), "want", JSON.stringify(b)); process.exit(1); } };
const tags = { a: ["who"], b: ["main", "who"], c: ["main"], d: [], e: ["main"], f: ["who"], g: ["alone"] }, of = ps => bundlesOf(ps, p => tags[p]);
eq(of([..."abcdefg"]), [{ tag: "who", plots: ["a", "f"] }, { tag: "main", plots: ["b", "c", "e"] }, "d", "g"]);  // b carries both: the tag of more plots (a tie: by name)
eq(of(["a", "c", "d"]), ["a", "c", "d"]);      // no tag shared: the plots as they were
eq(of(["b", "b2"].slice(0, 1)), ["b"]);          // one plot is no bundle
eq(bundlesOf(["a", "a2"], () => ["x", "x"]), [{ tag: "x", plots: ["a", "a2"] }]);  // a tag written twice counts once
console.log("bundle check ok");
