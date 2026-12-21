// The tree by meeting (app.js meetingsOf): meetings numbered by date, their tasks in the file's order, a plot under the
// first task whose tags it carries, the rest apart. Run from the repo root.
import { readFileSync } from "fs";
const src = readFileSync("room/site/app/app.js", "utf8").split("\n");
const p0 = "const meetingsOf = (tasks, tagsOf, pids) =>", line = src.find(l => l.startsWith(p0)) || (console.error("missing in app.js: " + p0), process.exit(1));
const meetingsOf = new Function(line + "\nreturn meetingsOf;")();
const eq = (a, b) => { if (JSON.stringify(a) !== JSON.stringify(b)) { console.error("got", JSON.stringify(a), "want", JSON.stringify(b)); process.exit(1); } };
const tasks = [{ name: "Jobs", meeting: "2026-09-15", tags: ["main"] }, { name: "Who", meeting: "2026-10-13", tags: ["who", "main"] },
  { name: "Data", meeting: "2026-09-15", tags: ["data"] }];
const tags = { a: ["main"], b: ["who"], c: ["data", "who"], d: [], e: ["other"] };
const { ms, rest } = meetingsOf(tasks, pid => tags[pid], Object.keys(tags));
eq(ms.map(m => [m.n, m.date, m.tasks.map(t => [t.k, t.name, t.plots])]), [
  [1, "2026-09-15", [[1, "Jobs", ["a"]], [2, "Data", []]]],
  [2, "2026-10-13", [[1, "Who", ["b", "c"]]]]]);                 // c carries data and who: the first task in the file wins
eq(rest, ["d", "e"]);                                            // no task's tags: apart
eq(meetingsOf([], pid => tags[pid], ["a"]), { ms: [], rest: ["a"] });
console.log("meeting check ok");
