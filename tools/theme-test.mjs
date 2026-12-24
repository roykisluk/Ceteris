// Light, dark or auto, one choice per computer (room/site/app/theme.js): what each kind of page reads, keeps and shows.
// Run from the repo root.
import { readFileSync } from "fs";
import vm from "vm";
const src = readFileSync("room/site/app/theme.js", "utf8");
const eq = (a, b, what) => { if (JSON.stringify(a) !== JSON.stringify(b)) { console.error(`${what}: got ${JSON.stringify(a)}, want ${JSON.stringify(b)}`); process.exit(1); } };

// one computer's browser: a cookie jar over all its hosts, a localStorage per origin, the system's setting
function computer(dark = false) {
  const jar = [], stores = {}, media = { matches: dark, heard: [], addEventListener(_, f) { this.heard.push(f); } };
  return { jar, stores, media, system(d) { media.matches = d; media.heard.forEach(f => f()); },
    open(origin, { room = true, app, mine } = {}) {
      const url = new URL(origin), at = h => url.hostname === h || url.hostname.endsWith("." + h), store = stores[url.origin] ||= {}, sent = [], heard = {};
      if (mine) store["cr2.theme"] = mine;
      const data = { theme: "light", ...(room ? { room: "1" } : {}) };
      const document = { documentElement: { dataset: data }, visibilityState: "visible", addEventListener: (k, f) => { heard[k] = f; },
        get cookie() { return jar.filter(c => at(c.host)).map(c => `${c.name}=${c.value}`).join("; "); },
        set cookie(s) {
          const [pair, ...rest] = s.split(";").map(x => x.trim()), [name, value] = pair.split("="), opt = Object.fromEntries(rest.map(x => x.split("=")).map(([k, v]) => [k.toLowerCase(), v ?? true]));
          const dom = opt.domain && opt.domain.replace(/^\./, "");
          if (dom && (!at(dom) || ["example", "org", "co.il"].includes(dom) || /^[\d.]+$/.test(dom))) return;  // not its own, or a public suffix: refused, as a browser does
          const host = dom || url.hostname, i = jar.findIndex(c => c.name === name && c.host === host);
          i >= 0 ? (jar[i].value = value) : jar.push({ name, value, host, secure: !!opt.secure });
        } };
      const window = { document, location: url, matchMedia: () => media, localStorage: { getItem: k => store[k] ?? null, setItem: (k, v) => { store[k] = String(v); } },
        ...(app !== undefined ? { CETERIS_THEME: app, webkit: { messageHandlers: { theme: { postMessage: v => sent.push(v) } } } } : {}) };
      window.window = window;
      vm.runInNewContext(src, window);
      return { t: window.THEME, shown: () => data.theme, sent, back: () => heard.visibilitychange && heard.visibilitychange() };
    } };
}
const A = "https://room.example.net", B = "https://other-room.example.net";

let c = computer(true), p = c.open(A);  // never chose: the system's, also when it changes with the page open
eq([p.t.get(), p.shown()], ["auto", "dark"], "auto"); c.system(false); eq(p.shown(), "light", "auto follows");
p.t.set("dark"); eq([p.t.get(), p.shown()], ["dark", "dark"], "a choice"); c.system(true); c.system(false); eq(p.shown(), "dark", "a choice does not follow the system");
let q = c.open(B); eq([q.t.get(), q.shown()], ["dark", "dark"], "another project's room");
eq(c.jar.map(k => [k.name, k.value, k.host, k.secure]), [["ceteris_theme", "dark", "example.net", true]], "one cookie, the theme only");
q.t.set("auto"); p.back(); eq([p.t.get(), p.shown()], ["auto", "light"], "a tab already open takes it when you return to it");
eq(computer().open(A).t.get(), "auto", "another computer");

c = computer(); c.open("http://127.0.0.1:8765").t.set("dark");  // rooms on this machine: one host, a port each
eq([c.open("http://127.0.0.1:8790").shown(), c.jar[0].host, c.jar[0].secure], ["dark", "127.0.0.1", false], "local rooms");
c = computer(); c.open("https://room.co.il").t.set("dark"); eq([c.jar[0].host, c.open("https://room.co.il").shown()], ["room.co.il", "dark"], "a parent that takes no cookie: the host's own");

c = computer(); p = c.open(A, { mine: "dark" }); eq(p.shown(), "dark", "an earlier choice stays"); eq(c.open(B, { mine: "light" }).shown(), "dark", "and is the one for all");
eq(computer(true).open(A, { mine: "purple" }).t.get(), "auto", "an unknown value");

c = computer(true); c.open(A).t.set("light"); p = c.open("https://site.example.net", { room: false });  // the published copy
eq([p.t.get(), p.shown()], ["auto", "dark"], "the public site does not read the rooms' choice");
const before = JSON.stringify(c.jar); p.t.set("light"); eq([p.shown(), JSON.stringify(c.jar) === before], ["light", true], "nor sets a cookie");
eq(c.open("https://site.example.net", { room: false }).t.get(), "light", "it remembers its own");

c = computer(); p = c.open("http://127.0.0.1:8766", { app: "dark" });  // the Mac app hands its own over
eq([p.shown(), p.sent, c.jar.length], ["dark", [], 0], "the app's"); p.t.set("auto"); eq(p.sent, ["auto"], "the app is told");
p = computer().open("http://127.0.0.1:8766", { app: "", mine: "dark" }); eq([p.shown(), p.sent], ["dark", ["dark"]], "the app had none: the page's earlier choice moves to it");
p = computer(true).open("http://127.0.0.1:8766", { app: "" }); eq([p.t.get(), p.sent], ["auto", []], "nobody chose");
console.log("theme check ok");
