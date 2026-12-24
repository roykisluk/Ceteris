#!/usr/bin/env python3
"""The index must be the same whatever is kept on disk (dashboard.py pdf_text, text.db): made with no cache, cold, warm, after a
PDF changed or went, and with a damaged cache; and one build serves everyone who waited for it.   Run by tools/pre-push."""
import json, os, shutil, subprocess, sys, tempfile, threading, time

ROOM = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "room")


def child(proj, how):
    """One start of the room, in this process: prints {index, reads: the PDFs pdftotext opened, kept: the files on disk}."""
    sys.argv = ["dashboard.py", "--project", proj]
    sys.path.insert(0, ROOM)
    import dashboard as d
    reads, run, count = [], subprocess.run, threading.Lock()

    def spy(cmd, *a, **k):
        if cmd[0] == "pdftotext":
            with count:
                reads.append(os.path.relpath(cmd[-2], d.ROOT))
        return run(cmd, *a, **k)
    subprocess.run = spy
    if how == "plain":  # the reference: every text read from the file itself, as before there was a cache
        d.pdf_text = lambda full: run(["pdftotext", "-l", "2", full, "-"], capture_output=True, text=True).stdout
        d.page_1 = lambda full: run(["pdftotext", "-l", "1", full, "-"], capture_output=True, text=True).stdout
        d.read_ahead = lambda paths: None
    if how == "two":  # two callers at once: one build
        built, real = [], d.index_now
        d.index_now = lambda: (built.append(1), time.sleep(0.3), real())[2]
        got = []
        ts = [threading.Thread(target=lambda: got.append(d.index_json())) for _ in range(3)]
        [t.start() for t in ts], [t.join() for t in ts]
        assert len(built) == 1 and len(set(got)) == 1, built
        d.index_json()
        assert len(built) == 2, "a later call must build again"
    ix = d.index_now()
    ix.pop("read")  # the time it was made
    print(json.dumps(dict(index=ix, reads=sorted(reads), kept=sorted(d.kept()), progress=d.READING), sort_keys=True))


def main():
    if not shutil.which("pdftotext"):
        return print("index cache not tested: no pdftotext")
    with tempfile.TemporaryDirectory() as t:
        p, home = os.path.join(t, "p"), os.path.join(t, "home")
        shutil.copytree(os.path.join(os.path.dirname(ROOM), "example"), p)
        os.makedirs(home)

        def start(how=""):
            r = subprocess.run([sys.executable, __file__, p, how], capture_output=True, text=True, env=dict(os.environ, HOME=home))
            assert r.returncode == 0, r.stderr
            return json.loads(r.stdout)
        start("plain")  # the first start of all writes .room/runs.tsv: every later one reads the same
        plain, cold, warm = start("plain"), start(), start()
        n = len(plain["reads"]) or len(cold["reads"])
        assert cold["index"] == plain["index"] and warm["index"] == plain["index"]
        assert n > 3 and len(set(cold["reads"])) == len(cold["reads"]), "each PDF is read once"
        assert cold["progress"] == [n, n] and warm["reads"] == [], (cold["progress"], warm["reads"])
        a, b, c = cold["reads"][:3]
        shutil.copy(os.path.join(p, b), os.path.join(p, a))  # one PDF redrawn
        one = start()
        assert one["reads"] == [a] and one["index"] == start("plain")["index"], one["reads"]
        os.remove(os.path.join(p, c))
        gone = start()
        assert c in one["kept"] and c not in gone["kept"] and gone["reads"] == [] and gone["index"] == start("plain")["index"]
        db = next(os.path.join(r, f) for r, _, fs in os.walk(home) for f in fs if f == "text.db")
        with open(db, "wb") as fh:
            fh.write(b"not a database" * 100)
        assert start()["index"] == gone["index"] and start()["reads"] == []  # a damaged cache is made anew
        shutil.rmtree(os.path.dirname(db))
        open(os.path.dirname(db), "w").close()  # nowhere to write it: slower, and the same
        assert start()["index"] == gone["index"]
        os.remove(os.path.dirname(db))
        start("two")
    print("index cache ok")


if __name__ == "__main__":
    child(*sys.argv[1:]) if len(sys.argv) > 1 else main()
