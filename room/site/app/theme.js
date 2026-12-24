/* Light, dark or auto (12-24), run in the page's head so the first thing drawn is already right: auto follows the system, also
   while the page is open. One choice per computer: the Mac app keeps it and hands it over (app/Ceteris.swift); in a browser a
   cookie that holds nothing else carries it to every room, on this host's ports or under the rooms' common domain. The
   published copy (no data-room) keeps to its own localStorage: no cookie read or set. */
"use strict";
window.THEME = (() => {
  const root = document.documentElement, KEY = "cr2.theme", COOKIE = "ceteris_theme", NAMES = ["auto", "light", "dark"];
  const dark = window.matchMedia("(prefers-color-scheme: dark)"), app = window.CETERIS_THEME !== undefined, room = "room" in root.dataset && !app;
  const known = v => NAMES.includes(v) ? v : "";
  const cookie = () => known((document.cookie.match(/(?:^|; )ceteris_theme=(\w+)/) || [])[1]);
  const local = () => { try { return known(window.localStorage.getItem(KEY)); } catch (e) { return ""; } };
  let now = (app ? known(window.CETERIS_THEME) : room ? cookie() : "") || local();
  function bake(v) {  // a year; some browsers keep a page's cookie a week, so each visit writes it again
    const { hostname: h, protocol } = window.location, up = h.split(".").slice(1).join("."), rest = `; path=/; max-age=31536000; samesite=lax${protocol === "https:" ? "; secure" : ""}`;
    if (/[a-z]/i.test(h) && up.includes(".")) document.cookie = `${COOKIE}=${v}; domain=${up}${rest}`;
    if (cookie() !== v) document.cookie = `${COOKIE}=${v}${rest}`;  // one host, or a parent that takes no cookie
  }
  function keep(v) {
    try { window.localStorage.setItem(KEY, v); } catch (e) { /* a private window: this page only */ }
    if (room) bake(v);
    if (app) window.webkit.messageHandlers.theme.postMessage(v);
  }
  const show = () => { root.dataset.theme = (now || "auto") === "auto" ? (dark.matches ? "dark" : "light") : now; };
  show();
  if (now && (room || app && !known(window.CETERIS_THEME))) keep(now);
  dark.addEventListener("change", show);
  document.addEventListener("visibilitychange", () => { const v = room && document.visibilityState === "visible" && cookie(); if (v && v !== now) { now = v; show(); api.changed(); } });
  const api = { get: () => now || "auto", set(v) { now = known(v) || "auto"; keep(now); show(); }, changed() {} };  // changed: app.js's, to redraw the switch
  return api;
})();
