# Changelog

One line for each change that asks a project to do something. Fetch updates with `git pull`.

## 2026-12-24
- Light, dark or auto: one choice per computer, for every room; whoever never chose gets Auto. To do: nothing.
- Your questions give Claude the plot's sources (the third column of `.room/about.tsv`). To do: nothing; rows without any work as before.
- A big project opens in seconds: the text of its PDFs is kept in `~/.cache/<name>-png/text.db`. To do: nothing.
- A Mac app: `app/install.sh PROJECT ...` puts it in `/Applications`; it starts and ends the room by itself. To do: nothing, it is optional.

## 2026-12-23
- 🎙 Talk is now 🎙 Call: a live call with Claude that listens all the time and can be talked over, with open speech models on
  the room's own machine in place of the browser's. To do: nothing, if `uv` is there; the first call downloads about 4 GB.
- Plots that share a tag fold into one bundle in the tree. To do: nothing; tags are `.room/tags.tsv`, as before.

## 2026-12-21
- The Brief (`/room?brief=`) and its chat column are gone, and so is Purpose · How · Results: each figure's details open
  with its Question (the meeting's words), Method (short bullets) and Conclusion (one sentence, no numbers), from
  `.room/about.tsv` with the columns `question`, `method` (bullets split by `|`) and `conclusion`. To do: rewrite the
  rows; until then an old file is read as the new columns, with `.room/whatis.tsv`'s question and answer first, and
  `--about-todo` lists every row. `docs/runs/takeaways_*.md` files are no longer shown (a coauthor's Claude still reads them).
- The tree is by meeting by default (`.room/tasks.tsv`); the "by task" box is gone. To do: nothing.
- A Read box greys plots out in the tree; under `--claude` the owner's marks go to `.room/readmarks.tsv`. To do: commit it
  or add it to `.gitignore`, as you like.
- 🎙 Talk moved to the top bar: a spoken conversation about the plot in focus, short answers read aloud, follow-ups kept
  per plot. Safari: the first Talk no longer stops before listening. To do: nothing.

## 2026-11-27
- The scripts behind `out/<run>/RELEASE/` figures are looked for in `code/results/` unless `.room/config.toml` sets
  `results_code` to another folder; their script ids are now `results:<script>`. To do: a project keeping those
  scripts elsewhere sets `results_code`; links to the old script ids change.

## 2026-11-21
- The hosted copy asks its room for the owner's archive and importance marks (`GET /api/marks`) and shows those over
  its `index.json`, which is only as new as the last publish: an item archived on the shared site no longer comes back
  on a refresh. To do: publish the hosted copy once, so it carries the new `app.js`.

## 2026-11-18
- A Brief mode, `/room?brief=<read date>`: one sitting's results ask by ask, from `docs/runs/takeaways_<read date>.md`
  with an `ask:` line per point and a `## Still open` section (README, "A sitting's brief"). The owner's questions
  there go to one thread per point. To do: nothing; older takeaways files list every point as an ask.
- The Brief has a chat column for the owner: one resumable Claude chat per sitting, kept in `.room/chats/` (ignored by
  git), not in the Q&A. To do: nothing.

## 2026-11-13
- First version: the engine (`room/dashboard.py`, `room/agent.py`, `room/project.py`, `room/site/`) and
  `tools/clean-check.sh`. A project runs it as `python3 ../ResearchRoom/room/dashboard.py --project .`, keeps its
  dashboard data in `.room/`, and sets its own values in `.room/config.toml`.
- `--publish` now checks the new deployment's own address after the deploy and exits with an error unless Access or
  the middleware closes it. The export names every output that is not in the room. Nothing to do in a project.
- An option is written in full (`--project`, not `--proj`), and a config value of the wrong type (a date that is
  not `YYYY-MM-DD`, a string where a list goes) stops the engine with one line naming the key. To do: nothing, unless
  a script of yours abbreviates an option.
