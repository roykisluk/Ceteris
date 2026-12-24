#!/usr/bin/env python3
"""A question about a plot gives Claude the plot's sources (.room/about.tsv, column 3): the owner's questions, typed and in a
call, and nobody else's; and no published file holds them.   Run by tools/pre-push."""
import json, os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROW = "tables/09_main_regressions_v2.csv#Outcome=Wages"
FIRST, OTHER = "Read them before you state any number", "another drawing"


def child(proj, out):
    sys.argv = ["dashboard.py", "--project", proj]
    sys.path.insert(0, os.path.join(HERE, "room"))
    import dashboard as d, agent, call
    fig = lambda n: "figures/" + n
    page = d.index_json().decode()  # what the room's page gets
    assert ROW not in page and "tables/x.csv#g=" not in page, "the index holds the sources"
    now = d.sources_of(fig("02_event_study_v2_wages.pdf"))
    assert ROW in now and FIRST in now and OTHER not in now, now
    old = d.sources_of(fig("02_event_study_v1_wages.pdf"))  # an older version on screen
    assert ROW in old and OTHER in old and "script" in old, old
    assert d.sources_of(fig("03_bite_binscatter_v1.pdf")) == ""  # a row without sources
    assert d.sources_of(fig("05_wage_growth_heatmap_v1.pdf")) == "" == d.sources_of("tables/08_summary_stats_v1.csv") == d.sources_of("../x")
    # a family merged by the room: the member on screen, never its neighbour, nor the family's first
    ix = json.loads(page)
    pid = next(k for k, p in ix["plots"].items() if any(f["path"].startswith("figures/10_") for f in p["files"].values()))
    assert pid.startswith("auto:") and len(ix["plots"][pid]["files"]) == 3, ix["plots"][pid]
    men, women, all_ = (d.sources_of(fig(f"10_gap_{g}_v1.png")) for g in ("men", "women", "all"))
    assert "#g=men" in men and "women" not in men and "#g=women" in women and "#g=men" not in women and all_ == "", (men, women, all_)
    # what Claude is asked
    hub = agent.Hub(fake=True)
    hub.sources = d.sources_of
    ctx = dict(title="Event study", variant="wages, v2", path=fig("02_event_study_v2_wages.pdf"), script="s.py")
    run = lambda role, c=ctx, pid="p": dict(pid=pid, text="Why?", ctx=c, who="Ann", role=role)
    owner, reader = hub.prompt_text(run("owner"), False, ""), hub.prompt_text(run("reader"), False, "")
    assert now in owner and owner.endswith("Ann's question: Why?"), owner
    assert ROW not in reader and FIRST not in reader and reader == owner.replace(now + "\n", ""), reader
    assert now in hub.prompt_text(run("owner"), True, "") and ROW not in hub.prompt_text(run("reader"), True, "")  # a follow-up
    assert now in hub.prompt_text(run("owner"), False, "Q: x") and ROW not in hub.prompt_text(run("reader"), False, "Q: x")
    for other in ("chat:2026-10-13:1", "sit:2026-10-13"):
        assert ROW not in hub.prompt_text(run("owner", pid=other), False, "")
    bare = hub.prompt_text(run("owner", dict(ctx, path=fig("03_bite_binscatter_v1.pdf"))), False, "")
    assert "Sources" not in bare and "\n\n\n" not in bare, bare
    c = call.Call.__new__(call.Call)
    c.hub, c.shown, c.picture = hub, None, lambda p, cap: ("", {})
    assert now in c.screen(ctx)[0]["text"] and "Sources" not in c.screen(dict(ctx, path=fig("03_bite_binscatter_v1.pdf")))[0]["text"]
    assert not any(ROW in json.dumps(x) for x in hub.view("reader").values())
    # what leaves this machine: the published copy, and the folder a coauthor's Claude reads
    d.export(os.path.join(out, "site")), d.reader_dir(os.path.join(out, "reader"))
    n = 0
    for top, _, fs in os.walk(out):
        for f in fs:
            n += 1
            with open(os.path.join(top, f), "rb") as fh:
                data = fh.read()
            assert ROW.encode() not in data and b"csv#Outcome=" not in data and b"tables/x.csv#g=" not in data, os.path.join(top, f)
    assert n > 20 and not os.path.exists(os.path.join(out, "reader", ".room")), n
    # redrawn since the page was read, and a row whose fingerprint is another drawing's
    p = os.path.join(proj, fig("02_event_study_v2_wages.pdf"))
    os.utime(p, (1, 1))
    assert OTHER in d.sources_of(fig("02_event_study_v2_wages.pdf"))
    shutil.copy(os.path.join(proj, fig("02_event_study_v2_hours.pdf")), p)
    d.index_json()
    late = d.sources_of(fig("02_event_study_v2_wages.pdf"))
    assert ROW in late and OTHER in late, late


def main():
    with tempfile.TemporaryDirectory() as t:
        p, home = os.path.join(t, "p"), os.path.join(t, "home")
        shutil.copytree(os.path.join(HERE, "example"), p)
        os.makedirs(home)
        png = os.path.join(p, "figures", "07_decomposition_v1.png")
        for g in ("men", "women", "all"):
            shutil.copy(png, os.path.join(p, "figures", f"10_gap_{g}_v1.png"))
            with open(os.path.join(p, "figures", f"10_gap_{g}_v1.txt"), "w") as fh:
                fh.write(f"The wage gap by year, {g}.")
        sys.argv = ["x", "--project", p]
        code = f"import sys; sys.path.insert(0, {os.path.join(HERE, 'room')!r}); sys.argv = ['x', '--project', {p!r}]; import dashboard as d; P = d.index_now(bundled=False)['plots']; print(*(d.fingerprint(P[f'figures/10_gap_{{g}}.png']) for g in ('men', 'women')))"
        env = dict(os.environ, HOME=home)
        r = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, env=env)
        assert r.returncode == 0, r.stderr
        with open(os.path.join(p, ".room", "about.tsv"), "a") as fh:
            for g, mark in zip(("men", "women"), r.stdout.split()):
                fh.write(f"figures/10_gap_{g}.png\t{mark}\ttables/x.csv#g={g}\t2026-11-03\tQ?\tM\tC.\n")
        r = subprocess.run([sys.executable, __file__, p, os.path.join(t, "out")], capture_output=True, text=True, env=env)
        assert r.returncode == 0, r.stderr[-1500:]
    print("sources ok")


if __name__ == "__main__":
    child(*sys.argv[1:]) if len(sys.argv) > 1 else main()
