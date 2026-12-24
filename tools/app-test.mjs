// The Mac app's side of the page: what it asks the page before it closes a room (app/Ceteris.swift, busyCheck), and what a
// call says when the microphone is blocked (call.js, blocked). Run from the repo root.
import { readFileSync } from "fs";
const die = m => { console.error(m); process.exit(1); };
const is = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) die(`got ${JSON.stringify(got)}, want ${JSON.stringify(want)}`); };
const swift = readFileSync("app/Ceteris.swift", "utf8"), call = readFileSync("room/site/app/call.js", "utf8");

// busyCheck: whether a call is on, and the server's word on a typed question
const js = (swift.match(/let busyCheck = """\n([\s\S]*?)"""/) || die("missing in Ceteris.swift: busyCheck"))[1];
const check = new (Object.getPrototypeOf(async () => {}).constructor)("window", "fetch", js);
const says = st => async url => { is(url, "/api/threads"); return { json: async () => ({ cards: {}, status: { st } }) }; };
is(await check({}, says("idle")), [false, "idle"]);
is(await check({ CALL: { on: false } }, says("writing")), [false, "writing"]);
is(await check({ CALL: { on: true } }, says("done")), [true, "done"]);
is(await check({ CALL: { on: true } }, async () => { throw new Error("no server"); }), [true, "idle"]);  // a room that is gone never blocks a quit

// blocked: the browser's words stay as they were; the app's name the one place its switch is, with a link the app lets through
const line = call.split("\n").find(l => l.startsWith("  const blocked = ")) || die("missing in call.js: blocked");
const blocked = new Function(line + "\nreturn blocked;")();
is(blocked("Mozilla/5.0 (Macintosh) Chrome/143.0 Safari/537.36"), ["The microphone is blocked: allow it for this address in the browser's site settings, and for the browser in System Settings › Privacy & Security › Microphone.", ""]);
const [text, link] = blocked("Mozilla/5.0 (Macintosh) AppleWebKit/605.1.15 (KHTML, like Gecko) CeterisApp");
if (/browser|address/.test(text) || !text.includes("System Settings › Privacy & Security › Microphone") || !text.includes("Ceteris")) die("the app's message: " + text);
is(link, (swift.match(/let microphoneSettings = "([^"]+)"/) || die("missing in Ceteris.swift: microphoneSettings"))[1]);
if (!/applicationNameForUserAgent = "CeterisApp"/.test(swift)) die("the app does not name itself to the page");
console.log("app page check ok");
