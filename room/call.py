"""A live call with Claude in the room (12-24): the page (site/app/call.js) sends what the owner said each time they stop
talking; the text goes to one Claude session kept open for the whole call, and each sentence it writes is spoken as soon as
it is written. The owner's alone, and only in a room under --claude; the exported site has neither the page's half nor this one.

    page --speech--> dashboard.py /api/voice/turn --> voice.py (hears) --> Claude --> voice.py (speaks) --audio--> page

Talking over the answer stops the sound in the page at once; when the new words arrive here (`turn`), the old answer is
interrupted, and Claude is told how much of it was heard. Words that come before any of the answer was heard belong to the
same question: a pause to think does not make two of it. A turn that holds no words, or only the answer's own sound come back
through the microphone, changes nothing and the page goes on playing.

    python3 room/call.py --selftest       # cutting sentences, the echo check, a scripted call; no model, no microphone
"""
import asyncio, base64, json, os, queue, re, shutil, subprocess, sys, threading, time, uuid

HERE = os.path.dirname(os.path.abspath(__file__))
SOCK = os.path.expanduser("~/.cache/ceteris/voice.sock")
LOG = os.path.expanduser("~/.cache/ceteris/voice.log")
GONE = 150  # seconds without a word from the page (it pings every 20) before a call is over

# a sentence's end: not after an abbreviation or an initial, and only before a space, so "0.5" stays whole
END = re.compile(r"(?<!\b[A-Za-z])(?<!\bvs)(?<!\bal)(?<!\be\.g)(?<!\bi\.e)(?<!\bDr)(?<!\bMr)[.!?…]+[\"”’)]*(?=\s)|\n+")


def cut(buf, first=False):
    """The next piece to speak and what is left; ("", buf) while there is none. The first piece of an answer may end at a
    comma, so a long opening sentence does not hold back the sound."""
    buf = buf.lstrip()
    if m := END.search(buf):
        return buf[:m.end()].strip(), buf[m.end():].lstrip()
    if first and len(buf) > 70 and (c := [m.end() for m in re.finditer(r"[,;:—](?=\s)", buf) if m.end() > 30]):
        return buf[:c[-1]].strip(), buf[c[-1]:].lstrip()
    return "", buf


def plain(s):
    """Text as it is said: no markdown."""
    s = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", s)
    return re.sub(r"\s+", " ", re.sub(r"[`*_#>|]", " ", s)).strip()


words = lambda s: re.findall(r"[^\W_]+", s.lower())


def echo(heard, spoken):
    """Did the microphone pick up the answer itself? Three words or more, nearly all of them in what was just spoken and in
    its order."""
    h, s, i, n = words(heard), words(spoken), 0, 0
    for w in h:
        if w in s[i:]:
            i, n = s.index(w, i) + 1, n + 1
    return len(h) >= 3 and n >= 0.8 * len(h)


def speech():
    """A connection to voice.py, or None while it starts (its models load in seconds; the very first time they are
    downloaded, which takes minutes)."""
    from multiprocessing.connection import Client
    try:
        return Client(SOCK)
    except OSError:
        pass
    if getattr(speech, "p", None) is None or speech.p.poll() is not None:
        os.makedirs(os.path.dirname(LOG), mode=0o700, exist_ok=True)
        with open(LOG, "a") as log:
            speech.p = subprocess.Popen([shutil.which("uv"), "run", "--quiet", "--script", os.path.join(HERE, "voice.py")],
                                        stdout=log, stderr=log, stdin=subprocess.DEVNULL, start_new_session=True)
    return None


class Call:
    def __init__(self, hub, model, ctx, picture):
        self.id, self.hub, self.model, self.picture = uuid.uuid4().hex, hub, model, picture
        self.cur, self.last, self.shown, self.note, self.lang, self.where, self.error = None, {}, None, "", "en", "", ""
        self.seen, self.over, self.primed, self.start = time.time(), False, False, {}
        self.loop = asyncio.new_event_loop()
        threading.Thread(target=self.loop.run_forever, daemon=True).start()
        self.do(self.open(ctx))
        threading.Thread(target=self.watch, daemon=True).start()

    def do(self, coro):
        return asyncio.run_coroutine_threadsafe(coro, self.loop)

    def watch(self):
        while not self.over and time.time() - self.seen < GONE:
            time.sleep(5)
        self.end()

    # ---- Claude: one session for the whole call
    async def open(self, ctx):
        self.busy = asyncio.Lock()
        try:
            if self.hub.fake:
                self.client = Fake()
            else:
                from claude_agent_sdk import ClaudeAgentOptions, ClaudeSDKClient, HookMatcher, types as T
                import agent
                ask, gate = self.hub.guards(lambda: self.cur, lambda: self.start)
                # the project's settings, not the user's: their hooks and writing rules are for a terminal, and slow the start
                self.client = ClaudeSDKClient(ClaudeAgentOptions(
                    cwd=agent.ROOT, model=self.model, effort="low", system_prompt=agent.CALL_SYS, setting_sources=["project", "local"],
                    tools=["Read", "Grep", "Glob", "Bash", "Edit", "Write"], can_use_tool=ask, include_partial_messages=True, permission_mode="default",
                    strict_mcp_config=True, thinking=T.ThinkingConfigAdaptive(type="adaptive"),
                    hooks={"PreToolUse": [HookMatcher(matcher="Bash", hooks=[gate], timeout=86400)]}))
                await self.client.connect()
            async with self.busy:  # it sees the plot before the first question, so that answer starts sooner
                await self.send(self.screen(ctx) + [text("The call starts now. Say only: Ready.")])
                async for _ in self.client.receive_response():
                    pass
            self.primed = True
        except Exception as e:
            self.error = f"Claude did not start: {type(e).__name__}: {e}"[:300]

    async def send(self, blocks):
        async def one():
            yield {"type": "user", "message": {"role": "user", "content": blocks}}
        await self.client.query(one())

    def screen(self, ctx):
        """What is on the screen, when it changed since the last question: the plot's picture and what the room says of it."""
        key = (ctx.get("path"), ctx.get("variant"))
        if key == self.shown:
            return []
        self.shown = key
        kind, data = self.picture(ctx.get("path", ""), ctx.get("caption", ""))
        lines = [f"On the screen now: {ctx.get('title', '')}", f"Showing: {ctx.get('variant', '')}", f"File: {ctx.get('path', '')}; drawn by {ctx.get('script', '')}"]
        lines += [f"{k}: {ctx[k.lower()]}" for k in ("Question", "Method", "Conclusion") if ctx.get(k.lower())]
        lines += [src] if (src := self.hub.sources(ctx.get("path", ""))) else []
        lines += [f"Also open beside it: {ctx['beside']}"] if ctx.get("beside") else []
        lines += [f"Caption: {data['caption']}"] if data.get("caption") else []
        lines += [f"The table:\n{data['text']}"] if data.get("text") else []
        pic = [{"type": "image", "source": {"type": "base64", "media_type": kind, "data": base64.b64encode(data["image"]).decode()}}] if kind else []
        return pic + [text("\n".join(lines))]

    async def answer(self, run, blocks):
        """One question to Claude; its words go to run["out"] as they are written, None at the end."""
        import agent
        hub, a, out = self.hub, run["a"], run["out"]
        hub.running += 1
        hub.set_status(st="thinking", plot=run["pid"], t0=a["t0"])
        try:
            async with self.busy:  # an interrupted answer ends first
                if not run["stop"]:
                    self.cur, before = run, asyncio.create_task(asyncio.to_thread(agent.dirty))
                    await self.send(blocks)
                    run["sent"] = True
                    if run["stop"]:  # they went on talking while it was sent
                        await self.client.interrupt()
                    said, steps, last = "", 0, 0.0
                    async for m in self.client.receive_response():
                        new = hub.take(a, m)
                        if len(a["steps"]) > steps:  # what it says before it looks something up is spoken too, as a sentence of its own
                            steps, new = len(a["steps"]), "\n"
                            out.put(("step", a["steps"][-1]))
                        if new and not run["stop"]:
                            said += new
                            out.put(("text", new))
                        if time.time() - last > 0.15:
                            hub.card(run["pid"], a)
                            last = time.time()
                    run["sent"], self.start = False, await before
            out.put(None)
            if run.get("merged"):
                return  # its cards went on to the longer question
            body = plain(a["b"]) or "(stopped before an answer)"
            first = cut(body + " ")[0] or body
            await asyncio.to_thread(hub.finish, run, self.start, f"Label: {run['text'][:60]}\nTitle: {first[:110]}\n{body}" + (" …" if run["stop"] and a["b"] else ""))
            hub.save(run["pid"])
        except Exception as e:
            a.update(live=False, h="The run failed", b=f"{type(e).__name__}: {e}")
            hub.card(run["pid"], a)
            out.put(("text", "\nSorry, something failed on my side. The details are on the card. "))
        finally:
            run["done"] = True
            out.put(None)
            hub.running -= 1
            hub.set_status(st="done" if not hub.running else hub.status["st"])

    def stop(self, said=""):
        """They talked over the answer, or pressed stop: end it, and remember for the next question what was heard of it."""
        run = self.cur
        if run is None or run["stop"]:
            return
        run["stop"] = True
        self.note = f"(They talked over you; of your last answer they heard only: \"{said}\")\n" if said else ""
        for c in [c for c in self.hub.cards.get(run["pid"], []) if c["k"] == "ok" and c["par"] == run["a"]["id"] and not c.get("res")]:
            self.hub.answer(c["id"], "deny")  # an approval nobody clicked
        if run["sent"]:
            self.do(self.client.interrupt())

    # ---- one turn, for the page: events as dicts, audio among them
    def turn(self, head, pcm):
        self.seen, t0 = time.time(), time.time()
        ctx, old = head.get("ctx") or {}, self.cur
        c = speech()
        if c is None:
            yield dict(t="none", why="the speech models are still loading")
            return
        c.send(("hear", pcm, head.get("lang") if head.get("lang") in ("he", "en") else "", self.lang, plain(ctx.get("title", ""))[:120]))
        said, self.lang = c.recv()
        if not words(said) or echo(said, head.get("playing") or ""):
            yield dict(t="none", heard=said)
            return
        yield dict(t="heard", text=said, lang=self.lang, ms=round((time.time() - t0) * 1000))
        pid = head["plot"]
        if head.get("over") or (old and not old["done"]):
            self.stop(head.get("heard") or "")
        if old and head.get("over") == "unheard" and old["pid"] == pid:  # still the same question, after a pause
            old["merged"] = True
            run = dict(old, text=f"{old['text']} {said}", merged=False)
            run["q"].update(h=run["text"])
            run["a"].update(b="", h="", by="", live=True, steps=[], t0=int(time.time() * 1000))
            self.hub.card(pid, run["q"]), self.hub.card(pid, run["a"])
            line = f"(They went on, before you answered:) {said}"
        else:
            last = self.last.get(pid)
            self.hub.paths[pid] = ctx.get("path", "")
            run = self.hub.new_run(pid, last or "plot", said, ctx, self.model, "low")
            line = said
        run.update(out=queue.Queue(), stop=False, sent=False, done=False)
        self.last[pid] = run["a"]["id"]
        self.cur = run
        blocks = self.screen(ctx) + [text(self.note + line)]
        self.note = ""
        self.do(self.answer(run, blocks))
        buf, first = "", True
        while not run["stop"]:
            try:
                ev = run["out"].get(timeout=10)
            except queue.Empty:
                yield dict(t="wait")  # a sign of life: the tunnel closes a silent stream
                continue
            if ev and ev[0] == "step":
                yield dict(t="step", text=ev[1][0])
                continue
            buf += ev[1] if ev else "\n"
            while True:
                piece, buf = cut(buf, first)
                if not piece:
                    break
                if not words(piece := plain(piece)):
                    continue
                first = False
                c.send(("say", piece))
                n = 0
                while (chunk := c.recv()) is not None:
                    if not run["stop"]:
                        yield dict(t="say", text="" if n else piece, audio=base64.b64encode(chunk).decode(), ms=round((time.time() - t0) * 1000))
                    n += 1
            if ev is None:
                break
        c.close()
        yield dict(t="done", stopped=run["stop"])

    def wake(self):
        """They started to talk: the GPU, idle since the last turn, runs up its clocks before the words arrive."""
        self.seen = time.time()
        if (c := speech()) is not None:
            c.send(("wake",))
            c.recv()
            c.close()

    def ping(self):
        """The page asks every 20 s, and more often until the call is ready: {ready, where, error}."""
        self.seen = time.time()
        c = speech()
        if c is not None:
            c.send(("ping",))
            self.where = c.recv()
            c.close()
        return dict(ready=c is not None and self.primed, where=self.where, error=self.error or crashed(), waiting="Claude" if c is not None else "the speech models")

    def end(self):
        if self.over:
            return
        self.over = True
        self.stop()

        async def bye():
            try:
                await self.client.disconnect()
            except Exception:
                pass
            self.loop.stop()
        self.do(bye())


def crashed():
    p = getattr(speech, "p", None)
    if p is None or p.poll() in (None, 0):
        return ""
    with open(LOG, encoding="utf-8", errors="replace") as fh:
        return "The speech models did not start: " + (fh.read().strip().splitlines() or ["no message"])[-1][:200]


text = lambda s: {"type": "text", "text": s}


class Fake:
    """--fake: a scripted answer, slow enough to be talked over. No model call."""
    def __init__(self):
        self.cut = False

    async def query(self, prompt):
        async for m in prompt:
            self.asked = m["message"]["content"][-1]["text"]
        self.cut = False

    async def interrupt(self):
        self.cut = True

    async def disconnect(self):
        pass

    async def receive_response(self):
        class StreamEvent:
            parent_tool_use_id = None
        for w in ("(fake) The two lines move together before the raise. After it they part, by about half a percent. "
                  "The gap stays open until the end. Shall I go on? ").split(" "):
            if self.cut:
                break
            m = StreamEvent()
            m.event = dict(type="content_block_delta", delta=dict(type="text_delta", text=w + " "))
            yield m
            await asyncio.sleep(0.02)


def selftest():
    assert cut("The gap is 0.5 percent. It") == ("The gap is 0.5 percent.", "It") and cut("The gap is 0.5") == ("", "The gap is 0.5")
    assert cut("As in Card et al. the") == ("", "As in Card et al. the") and cut("Teens vs. adults, e.g. here") == ("", "Teens vs. adults, e.g. here")
    assert cut("Yes. No.") == ("Yes.", "No.") and cut("Let me check\nIt") == ("Let me check", "It") and cut("\nOne.\n") == ("One.", "")
    long = "Before the raise the two groups move together quite closely, and after the raise they"
    assert cut(long) == ("", long) and cut(long, True)[0].endswith("closely,")
    assert plain("**Yes**, see [this](x) `now`") == "Yes , see this now"
    assert echo("move together before the raise", "The two lines move together before the raise. After it") and not echo("wait what about the raise", "move together before the raise")
    assert not echo("yes", "yes it is") and echo("המילים האלה חוזרות", "כל המילים האלה חוזרות שוב")
    # a scripted call: a question, talking over the answer, a pause inside a question, a cough
    sys.path.insert(0, HERE)
    import agent
    hub, heard = agent.Hub(fake=True), []

    class Ear:  # voice.py's half: hears the bytes as text, speaks one short chunk per sentence
        def send(self, m):
            self.out = [(m[1].decode(), "en")] if m[0] == "hear" else [b"\0\0", None] if m[0] == "say" else ["CPU"]
        recv = lambda self: self.out.pop(0)
        close = lambda self: None
    global speech
    real, speech = speech, lambda: Ear()
    try:
        call = Call(hub, "opus", {}, lambda p, c: ("", {}))
        ready = lambda: any(call.ping()["ready"] or time.sleep(0.05) for _ in range(100))
        assert ready(), call.ping()
        ask = lambda t, **kw: call.turn(dict(plot="p", ctx=dict(path="figures/a.pdf"), **kw), t.encode())
        got = list(ask("what is this"))
        assert [e["t"] for e in got] == ["heard"] + ["say"] * 4 + ["done"], got
        assert got[1]["text"] == "(fake) The two lines move together before the raise.", got[1]
        assert call.client.asked == "what is this", call.client.asked
        g = ask("and after")
        assert next(g)["t"] == "heard" and next(g)["t"] == "say"
        assert [e["t"] for e in ask("...")] == ["none"] and not call.cur["stop"]  # a cough: the answer goes on
        assert [e["t"] for e in ask("lines move together before the raise", playing="The two lines move together before the raise.")] == ["none"] and not call.cur["stop"]
        g2 = ask("wait stop", heard="The two lines", over="speaking")
        assert next(g2)["t"] == "heard" and next(g2)["t"] == "say" and list(g)[-1] == dict(t="done", stopped=True)
        assert "heard only: \"The two lines\"" in call.client.asked and call.client.asked.endswith("wait stop"), call.client.asked
        list(g2)
        list(ask("and the teens"))
        assert call.client.asked == "and the teens", call.client.asked  # after an answer heard to its end: no note
        qa = lambda: [c["h"] for c in hub.cards["p"] if c["k"] in "qa"]
        n = len(qa())
        g3 = ask("so why does")
        assert next(g3)["t"] == "heard"
        threading.Thread(target=lambda: heard.extend(g3), daemon=True).start()
        while not call.cur or call.cur["text"] != "so why does":
            time.sleep(0.005)
        g4 = ask("the gap open", over="unheard")
        list(g4)
        assert len(qa()) == n + 2 and qa()[-2] == "so why does the gap open", qa()  # one question: nothing was said between its halves
        time.sleep(0.3)
        assert not [c for c in hub.cards["p"] if c.get("live")], hub.cards["p"]
        call.end()
        assert call.over and hub.running == 0
    finally:
        speech = real
    print("call selftest ok")


if __name__ == "__main__" and "--selftest" in sys.argv:
    selftest()
