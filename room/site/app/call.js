/* A live call with Claude (12-24): 🎙 Call in the top bar. The microphone stays open; Silero's voice detection, running in the
   page, finds where you start and stop talking; each stretch of speech goes to the room (api/voice/turn, room/call.py),
   which answers with sound, sentence by sentence. Talk over it and it goes quiet at once: the sound first drops, stops
   once you have really said something, and goes on if it was a cough or its own echo. The question and the answer also land as
   cards in the plot's Claude fold. app.js loads this file only where the room offers calls; the exported site has no copy. */
"use strict";
window.CALL = (() => {
  const C = { on: false, st: "", you: "", it: "", err: "", muted: false, lang: store.get("calllang", ""), id: "", log: [], fix: "" };
  // ms of silence before a turn is sent. Short, because it costs little to be wrong: go on talking before the answer
  // sounds (some two seconds) and the two halves become one question (room/call.py turn)
  const QUIET = 400;
  const FREE = { positiveSpeechThreshold: 0.5, negativeSpeechThreshold: 0.35, minSpeechMs: 200 }, OVER = { positiveSpeechThreshold: 0.75, negativeSpeechThreshold: 0.5, minSpeechMs: 300 };
  let mic, ear, mouth, vol, out, det, timer, pingT, at = 0, queue = [], active = null, talking = false, level = 0, fresh = false, over = "", playing = "";  // fresh: an answer is on its way and none of it was heard

  /* ---- the panel, outside the room's own render, so a redrawn page does not touch it */
  // [what a blocked microphone needs, a link to the switch]: the Mac app (app/Ceteris.swift) has one switch, a browser two
  const blocked = ua => /CeterisApp/.test(ua) ? ["The microphone is blocked: turn on Ceteris in System Settings › Privacy & Security › Microphone.", "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"] : ["The microphone is blocked: allow it for this address in the browser's site settings, and for the browser in System Settings › Privacy & Security › Microphone.", ""];
  const box = () => document.getElementById("call") || document.body.appendChild(Object.assign(document.createElement("div"), { id: "call" }));
  const NAMES = { connecting: "Connecting…", listening: "Listening", hearing: "Listening…", thinking: "Thinking…", speaking: "Speaking" };
  function draw() {
    const b = box(); b.hidden = !C.on && !C.err; b.className = C.muted ? "muted" : C.st;
    if (b.hidden) return;
    if (!C.on) { b.innerHTML = `<div class="call-t"><b>No call</b><span class="call-it">${esc(C.err)}</span></div>${C.fix ? `<a class="btn" href="${esc(C.fix)}">Open Settings</a>` : ""}<button class="btn" data-call="clear">Close</button>`; return; }
    const c = focused(), about = c ? P[c.pid].title : "no plot open";
    if (!b.querySelector(".orb")) b.innerHTML = `<button class="orb" data-call="hush" title="stop the answer"><i></i></button><div class="call-t" aria-live="polite"><b></b><span class="call-you" dir="auto"></span><span class="call-it"></span></div>
      <button class="btn" data-call="mute"></button><select id="calllang" title="the language you speak; answers are in English"><option value="">Hebrew + English</option><option value="en">English</option><option value="he">Hebrew</option></select><button class="btn end" data-call="end" title="end the call (Esc)">End</button>`;
    const put = (q, t) => { const e = b.querySelector(q); if (e.textContent !== t) e.textContent = t; };
    put("b", `${C.muted ? "Muted" : NAMES[C.st] || ""} · ${about}`); put(".call-you", C.you ? `“${C.you}”` : ""); put(".call-it", C.err || C.it);
    put("[data-call=mute]", C.muted ? "Unmute" : "Mute"); b.querySelector("select").value = C.lang;
  }
  function set(st, more = {}) { Object.assign(C, { st }, more); if (det) det.setOptions(st === "speaking" ? OVER : FREE); draw(); }

  /* ---- the sound: chunks queued end to end on one clock, so what was heard when you broke in is known to the word */
  function play(text, b64) {
    const raw = Uint8Array.from(atob(b64), c => c.charCodeAt(0)), pcm = new Int16Array(raw.buffer), buf = mouth.createBuffer(1, pcm.length || 1, 24000), d = buf.getChannelData(0);
    for (let i = 0; i < pcm.length; i++) d[i] = pcm[i] / 32768;
    const s = mouth.createBufferSource(); s.buffer = buf; s.connect(vol);
    at = Math.max(mouth.currentTime + 0.02, at); s.start(at);
    queue.push({ s, text, from: at, to: at += buf.duration });
  }
  const sounding = () => queue.length > 0 && mouth.currentTime < at;
  const heardOf = () => queue.map(q => q.text.slice(0, Math.ceil(q.text.length * Math.min(1, Math.max(0, (mouth.currentTime - q.from) / (q.to - q.from)))))).join(" ").trim();
  function broke() {  // you started to talk: over what? The words sounding just then tell your voice from its echo
    const now = mouth.currentTime; if (sounding() && now >= queue[0].from) fresh = false;
    over = sounding() && !fresh ? "speaking" : fresh ? "unheard" : ""; playing = over === "speaking" ? queue.filter(q => q.from <= now + 1 && q.to > now - 2).map(q => q.text).join(" ") : "";
    api("wake", { id: C.id }).catch(() => {});
  }
  function hush() { queue.forEach(q => { try { q.s.stop(); } catch (e) {} }); queue = []; at = 0; }
  const loud = v => vol.gain.setTargetAtTime(v, mouth.currentTime, 0.03);
  function chime() {  // two soft notes: the call is ready, without looking
    [[520, 0], [780, 0.12]].forEach(([f, t]) => { const o = mouth.createOscillator(), g = mouth.createGain(); o.frequency.value = f; o.connect(g); g.connect(vol);
      const s = mouth.currentTime + t; g.gain.setValueAtTime(0, s); g.gain.linearRampToValueAtTime(0.12, s + 0.02); g.gain.exponentialRampToValueAtTime(0.001, s + 0.25); o.start(s); o.stop(s + 0.3); });
  }

  /* ---- what is on the screen: goes with every turn, so you can switch plots in mid-call */
  function ctx() {
    const c = focused(), p = P[c.pid], f = fileOf(c), a = f.about || p.about || {};
    return { title: p.title, variant: label(c.pid, c.v), path: f.path, script: p.script, caption: f.caption_txt ? f.path.replace(/\.[^.]+$/, ".txt") : "", question: a.question || "", method: (a.method || []).join("; "),
      conclusion: a.conclusion || "", beside: S.cards.filter(d => d !== c).map(d => P[d.pid].title).join("; ") };
  }
  const api = (what, body) => fetch("api/voice/" + what, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });

  async function turn(audio) {
    talking = false;
    const c = focused(), me = {}, t0 = performance.now() - QUIET;  // when you stopped talking
    if (C.muted || !c) { back(); return; }
    const pcm = new Int16Array(Math.min(audio.length, 1900000)); for (let i = 0, k = audio.length - pcm.length; i < pcm.length; i++) pcm[i] = Math.max(-1, Math.min(1, audio[k + i])) * 32767;
    const said = heardOf(), log = { t0, audio: audio.length / 16000 };
    if (!sounding()) set("thinking");
    try {
      const r = await fetch("api/voice/turn", { method: "POST", body: new Blob([JSON.stringify({ id: C.id, plot: c.pid, ctx: ctx(), lang: C.lang, over, playing, heard: over === "speaking" ? said : "" }) + "\n", pcm.buffer]) });
      if (r.status === 410) return end("The room ended the call. Press Call to start again.");
      if (!r.ok) throw new Error(r.status);
      const rd = r.body.getReader(), dec = new TextDecoder(); let buf = "";
      for (;;) {
        const { done, value } = await rd.read(); if (done || !C.on) break;
        buf += dec.decode(value, { stream: true });
        for (let i; (i = buf.indexOf("\n\n")) >= 0;) { const ev = JSON.parse(buf.slice(6, i)); buf = buf.slice(i + 2); on(ev, me, log); }
      }
      if (active === me) { active = null; if (!queue.length) fresh = false; if (!sounding() && !talking) set("listening"); }
    } catch (e) { if (C.on) { back(); C.err = "The room did not answer. Try again."; draw(); } }
  }
  function on(ev, me, log) {
    if (ev.t === "none") { log.none = ev.heard ?? ev.why; C.log.push(log); back(); }
    if (ev.t === "heard") { hush(); fresh = true; mouth.resume(); loud(1); active = me; Object.assign(log, { heard: ev.text, lang: ev.lang, stt: ev.ms, heardAt: performance.now() - log.t0 }); C.log.push(log); if (!talking) set("thinking", { you: ev.text, it: "", err: "" }); }
    if (active !== me) return;
    if (ev.t === "step" && !talking && !sounding()) set("thinking", { it: "looking something up…" });
    if (ev.t === "say") { play(ev.text, ev.audio); if (!log.first) log.first = performance.now() - log.t0 + 20; (log.said = log.said || []).push(ev.text); }
    if (ev.t === "done") log.done = performance.now() - log.t0;
  }
  function back() { mouth.resume(); loud(1); if (!talking) set(sounding() ? "speaking" : active ? "thinking" : "listening"); }  // it was nothing: go on where it was

  /* ---- the microphone and the voice detection */
  const load = src => new Promise((ok, no) => { if (document.querySelector(`script[src="${src}"]`)) return ok(); const s = document.createElement("script"); s.src = src; s.onload = ok; s.onerror = () => no(new Error("the voice detection did not load")); document.head.appendChild(s); });
  async function start() {
    if (C.on) return;
    if (!focused()) { C.fix = ""; C.err = "Open a plot first: the call is about the plot on the screen."; return draw(); }
    Object.assign(C, { on: true, fix: "", err: "", you: "", it: "", muted: false, id: "", log: [] }); talking = fresh = false; queue = []; at = 0; active = null; set("connecting"); render();
    try {
      ear = new AudioContext(); mouth = new AudioContext({ sampleRate: 24000 }); mouth.resume();  // in the click, or the browser keeps them silent
      vol = mouth.createGain(); out = mouth.createAnalyser(); out.fftSize = 256; vol.connect(out); out.connect(mouth.destination);
      if (!navigator.mediaDevices) throw new Error("the browser gives a microphone only to 127.0.0.1 or an https address");
      mic = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true, channelCount: 1 } });
      const s = api("start", { model: S.model, ctx: ctx() }).then(r => r.ok ? r.json() : Promise.reject(new Error("the room refused the call")));
      const at = new URL("vad/", location.href).href;
      await load(at + "ort.wasm.min.js"); await load(at + "bundle.min.js"); ort.env.wasm.numThreads = 1;
      det = await vad.MicVAD.new({ model: "v6", baseAssetPath: at, onnxWASMBasePath: at, audioContext: ear, getStream: async () => mic, startOnLoad: false, redemptionMs: QUIET, preSpeechPadMs: 400, ...FREE,
        onFrameProcessed: (p, f) => { let e = 0; for (const x of f) e += x * x; level = Math.sqrt(e / f.length); },
        onSpeechStart: () => { broke(); if (sounding()) loud(0.25); },
        onSpeechRealStart: () => { if (C.muted) return; talking = true; mouth.suspend(); set("hearing"); },
        onVADMisfire: () => { talking = false; back(); }, onSpeechEnd: turn });
      C.id = (await s).id;
      for (;;) { if (!C.on) return;
        const p = await (await api("ping", { id: C.id })).json(); if (p.error) throw new Error(p.error); if (p.ready) { C.where = p.where; break; }
        C.it = `waiting for ${p.waiting}…`; draw(); await new Promise(r => setTimeout(r, 700)); }
      if (!C.on) return;
      ear.resume(); await det.start(); chime(); set("listening", { it: /busy/.test(C.where) ? "The GPU is busy with another job, so answers are slower." : "" });
      pingT = setInterval(() => api("ping", { id: C.id }).then(r => { if (r.status === 410) end("The room ended the call. Press Call to start again."); }, () => {}), 20000);
      timer = setInterval(tick, 60);
    } catch (e) {
      const [text, link] = blocked(navigator.userAgent), why = { NotAllowedError: text, NotFoundError: "No microphone found." }[e.name];
      if (e.name === "NotAllowedError") C.fix = link;
      end(why || `The call did not start: ${e.message || e}`);
    }
  }
  function tick() {
    if (!C.on) return;
    const play = sounding() && mouth.state === "running";
    if (play && mouth.currentTime >= queue[0].from) fresh = false;
    if (play && C.st !== "speaking" && !talking) set("speaking");
    if (!play && C.st === "speaking" && !talking) { queue = []; set(active ? "thinking" : "listening"); }
    if (play) { const q = queue.find(q => q.from <= mouth.currentTime && mouth.currentTime < q.to); if (q && q.text && C.it !== q.text) { C.it = q.text; draw(); } }
    let v = level * 6;
    if (play) { const d = new Uint8Array(out.frequencyBinCount); out.getByteFrequencyData(d); v = d.reduce((a, b) => a + b, 0) / d.length / 90; }
    const orb = document.querySelector("#call .orb i"); if (orb) orb.style.transform = `scale(${(0.72 + 0.4 * Math.min(1, C.muted && !play ? 0 : v)).toFixed(3)})`;
  }
  function end(why = "") {
    if (!C.on) return;
    clearInterval(timer); clearInterval(pingT); if (mouth) hush();
    if (C.id) api("end", { id: C.id }).catch(() => {});
    Object.assign(C, { on: false, st: "", err: why, id: "" });
    const d = det; det = null; if (d) d.destroy().catch(() => {});
    if (mic) mic.getTracks().forEach(t => t.stop());
    [ear, mouth].forEach(x => { if (x && x.state !== "closed") x.close().catch(() => {}); }); mic = null;
    box().innerHTML = ""; draw(); render();
  }
  document.addEventListener("click", e => {
    const t = e.target.closest("[data-call]"); if (!t) return;
    const k = t.dataset.call;
    if (k === "end") end(); if (k === "clear") { C.err = C.fix = ""; draw(); }
    if (k === "mute") { C.muted = !C.muted; mic.getTracks().forEach(x => { x.enabled = !C.muted; }); draw(); }
    if (k === "hush" && (sounding() || active)) { api("stop", { id: C.id, heard: heardOf() }); hush(); active = null; fresh = false; set("listening"); }
  });
  document.addEventListener("change", e => { if (e.target.id === "calllang") { C.lang = e.target.value; store.set("calllang", C.lang); } });
  addEventListener("pagehide", () => { if (C.on && C.id) navigator.sendBeacon("api/voice/end", JSON.stringify({ id: C.id })); });
  return Object.assign(C, { start, end, draw });
})();
