// The page while the index is made (app.js waitText): only true numbers, and never a number when nothing is read. Run from the repo root.
import { readFileSync } from "fs";
const p0 = "const waitText = ", line = readFileSync("room/site/app/app.js", "utf8").split("\n").find(l => l.startsWith(p0)) || (console.error("missing in app.js: " + p0), process.exit(1));
const say = new Function(line + "\nreturn waitText;")();
const has = (n, want, not = "\0") => { const t = say(n); if (!t.includes(want) || t.includes(not)) { console.error(`${JSON.stringify(n)}: "${t}"`); process.exit(1); } };
has([0, 0], "Loading the index", "0");          // a second start
has([1240, 2880], "1,240 of 2,880 files");
has([2880, 2880], "Putting the room together", "2,880");
console.log("reading check ok");
