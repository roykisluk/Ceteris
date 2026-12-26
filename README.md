# Ceteris

**Website: [ceteris.roykisluk.com](https://ceteris.roykisluk.com)**, with a [live demo](https://ceteris.roykisluk.com/demo/).

A dashboard for an empirical research project. It reads the figures and tables your scripts already write, and shows
them as a *room*: one card per plot, its versions and variants behind switches, grouped by the date you read each
result. You run it on your own project; nothing is uploaded unless you publish it yourself.
On a card with several versions, `⇆ v1` opens the older version beside it (cards of one plot zoom together) and `◐`
flips the two in place, so small changes stand out.

![The room: plots grouped by meeting, task and tag on the left, four open cards, the details of one on the right](landing/room.webp)

## What you need
- Python 3.11 or newer, and poppler (`pdftoppm`) to show PDF figures: `apt install poppler-utils` or `brew install poppler`.
- Nothing else for local use: the server is standard library only.
- Only to publish: node (`npx wrangler`). Only for the Claude panel: `claude-agent-sdk`, and `pyjwt` for the web room.

## Try it
```
git clone <this repository's URL> Ceteris
python3 Ceteris/room/dashboard.py --project Ceteris/example
```
Open http://127.0.0.1:8765/room. The example is a made-up study of a minimum-wage rise in an invented region, drawn by
`example/make.py`: nine plots from three sittings, with versions, switches, equations, captions, and the `.room/` files
that name, tag and explain them. A link can open cards: `/room?open=<plot id>&open=<plot id>`. For your own project,
clone this repository beside it and run, from the project folder:
```
python3 ../Ceteris/room/dashboard.py --project .
```

## What the dashboard expects from a project
- **Required:** a `figures/` or a `tables/` folder, with outputs named `N_name_vK.ext`: `N` is a script number of two
  or three digits and `K` the version, as in `02_shares_v1.png`. The newest version is shown; older ones are flagged
  `superseded` at `/all`.
- **Optional, and switched on by being there:** `code/local/N_name_vK.py` (the script that writes the outputs
  numbered `N`: its link, and a flag when an output needs a rerun, see below); `docs/findings.md` (the overview at `/`;
  format in `example/docs/findings.md`); `docs/runs/readout_<date>_<label>.md` and `out/N_name_vK/RELEASE/` (results,
  dated by the commit that added the read-out); `docs/log/`.
  An output whose number no script carries is a plot of its own. We note one limit: a file not named `N_name_vK.ext`,
  or one whose number several scripts carry while none matches its first word, is listed at `/all` only; the export
  names each such file.
- **Question · Method · Conclusion** (optional): `.room/about.tsv`, one row per figure, tab-separated: the plot id, the
  fingerprint of the files it was written about (`--about-todo` gives it), its sources, the date approved, then the three
  parts. The **question** in the meeting's own words; the **method** as a few short bullets, `|` between them; the
  **conclusion** one plain sentence with no numbers (the room flags a number in it). They open at the top of the plot's
  details. `--about-todo` lists the figures with no row, or one written about an older drawing, with the task each one
  answers. A file still in the old Purpose / How / Results columns is read as Question / Method / Conclusion and listed
  by `--about-todo` for a rewrite. The sources are the result rows behind the figure, `path#column=value&column=value`,
  `;` between them: with the Claude panel on, your question about that figure, typed or in a call, carries them, so Claude
  reads the numbers before it states one. They stay on your machine: neither the published copy nor a coauthor's Claude gets
  them. Example: `example/.room/about.tsv`.
- **Meetings and tasks** (optional): `.room/tasks.tsv`, one line per task a meeting set, `<task><TAB><meeting
  date><TAB><tag>, <tag>`. The tree then reads Meeting 1, 2, … (by date, the newest first), each meeting's tasks as Task
  1, 2, … in the file's order, and under each task the plots carrying its tags (a plot goes to the first task that fits);
  then the plots no task asked for. Without it, or with "by read date" picked, the tree is by read date.
- **Files a figure script may write beside an output** (`<stem>` is the file name without its extension):
  `<stem>.txt`, the caption; `<stem>.eq.json`, the estimating equation as `{"eq": "<TeX>", "notes": [...]}`;
  `<stem>.variant.json`, the family a figure belongs to and its option on each switch; `<stem>.ptype`, the plot type;
  `<stem>.layers.svg`, the same page as an SVG whose series can be switched off: each series' marks carry the id
  `ser-<i>-<j>`, its legend text and handle `ser-<i>-leg` and `ser-<i>-legh`, and the root lists the labels as
  `data-series`. The room shows it in place of the image, with one chip per series; `example/make.py` writes one.

## The project's own data: `.room/`
The dashboard keeps what belongs to your project in `.room/`, inside the project: titles, tags, tasks and the like as
tab-separated files, your icons, and `config.toml`. Every setting is optional. `example/.room/config.toml` lists all of
them with a comment each; a key that is not on that list stops the dashboard with a message that names it.

**Which outputs need a rerun.** The room records in `.room/runs.tsv` (commit it) the md5 of each newest output and of
what it was made from when it was written: its script version, plus what you list in `.room/inputs.tsv`, one line per
script, `N<TAB>path or glob, ...` (`*` for every script, for shared helpers; `#` starts a comment). An output whose
sources changed since is flagged `stale`, and so is any output that reads it; hover the flag for the reason. An output
with no record yet is flagged `older` when a source is newer than it, by date. `python3 room/dashboard.py --project .
--check` lists them all and exits 1 if there are any; in a pre-push hook, add `|| true` to warn without blocking. A rerun
that writes the same bytes clears the flag on the machine that wrote the record, by the output's new date; elsewhere
(another machine, a fresh clone) it keeps the flag until the output's bytes change. We note one limit: a comment-only
edit of a script counts as a change.

## Reading in the room
- **Bundles**: in a group of the tree, the plots that share a tag fold into one row, with a picture of four of them. A click
  on the picture or the name shows them all in the middle, a click on one opens it, and `‹ ›` (or ↑ ↓) then go through the
  rest; "beside" adds a plot to the open cards, and the row's triangle unfolds the list in the tree. A plot with several
  tags goes to the one most of its group carries. Bundles are off while you filter by a tag or a word, and by script.
- **Auto, Light, Dark** (top left): Auto follows the computer's own setting, also while the page is open, and is where everyone starts. The
  choice is one per computer, for all your projects: in a browser a cookie carries it between rooms (on one machine, or under
  one parent domain such as `a.example.org` and `b.example.org`), and the Mac app keeps its own, window frame included. We note two limits: the
  app and a browser do not share it, and some browsers forget such a cookie after a week without a visit. The published copy sets no cookie
  and shares nothing with the rooms.
- **Read**: the box in a plot's details greys it out in the tree, and a task or meeting once all of it is read, until a
  newer file of the plot is drawn. With the Claude panel on, the owner's marks are kept in `.room/readmarks.tsv`, so
  every device of theirs shares them (add it to `.gitignore` to keep them out of git); anyone else's stay in their browser.
- **Details** (in the top bar): Side puts a plot's details beside the cards, Below puts them under the cards (a grip sets
  their height), and Auto picks Below on a touch screen under 1400 px wide, such as an iPad either way up, or in any
  window under 1100 px.
- **🎙 Call** (top bar, in your own room with the Claude panel on): a live call with Claude about the plot in focus. Talk, in
  English or Hebrew; it answers aloud, in English, about three seconds after you stop. Talk over it and it goes quiet at
  once and listens. Switch plots in mid-call and it sees the new one. See *The live call* below.

## A big project
A first start reads the text of every PDF the room shows, several at once, and the page counts them: about ten seconds for 2,900 files on a
Mac. The text is kept in `~/.cache/<name>-png/text.db`, beside the drawn pages, so a later start reads only new and changed files.
Deleting that folder is safe; the next start fills it again.

## Publishing (optional)
`--export DIR` writes the room as static files that any static host can serve. The built-in recipe is Cloudflare Pages
behind Cloudflare Access:
1. Create a Pages project and an Access application that covers its hosts (plus a Bypass rule for `/favicon.ico` and
   `/apple-touch-icon.png`, which browsers fetch without a login).
2. Fill in `[hosted]` in `.room/config.toml`.
3. Run `python3 ../Ceteris/room/dashboard.py --project . --publish`.

Publishing refuses to deploy unless each listed host still redirects to your Access login. After a deploy it also
checks the deployment's own address (`<hash>.<project>.pages.dev`, which every deploy gets): Access must cover it, or
the site's middleware must refuse it. If neither holds, it says so and exits with an error. `.room/site/` is the publish
folder, a full copy of the export: add it to your `.gitignore`. We note one limit: file paths on the published copy keep
your script numbers and names; only the labelled name fields are blanked.

## The Claude panel (optional)
`uv run --with claude-agent-sdk python ../Ceteris/room/dashboard.py --project . --claude` adds a panel that
answers questions about a plot with Claude Code. It runs on the Claude Code login of whoever starts the server, with
that person's settings, and it can edit, commit and push in the project. It is for the project's owner only: do not
expose it to anyone else. Collaborators get the published copy, which has no panel.
You pick Opus or Sonnet and the effort for each question (Opus on medium by default). When an answer needs data or a
script the project does not have, Claude says so and offers an issue card; its button runs `gh issue create` in the
project, so it needs the GitHub CLI, logged in.
On a server, `tools/room-tunnel.sh` keeps one Cloudflare tunnel up for every room, and `tools/room-server.sh` keeps one
project's room up behind it, restarting it when its clone or the engine moves; their first lines give the cron lines.

The published copy can carry the Claude Q&A too, for everyone its Access app lets in. Set `[hosted] qa` to the room's
address: the publish then adds a Pages function that forwards the Q&A to the room, with a Cloudflare Access service
token (the Pages secrets `QA_CLIENT_ID` and `QA_CLIENT_SECRET`) and the reader's own Access login, which the room
checks (the room's env: `QA_SERVICE_ID`, the token's client id, and `PAGES_AUD`, the site's Access tag). The owner
(`[hosted] emails`) keeps the full panel. Everyone else gets a read-only Claude: it reads only a folder holding what
the site shows plus the tracked code, has no other tool and no approvals, and defaults to Sonnet. When the room is
down, the site works and the panel says so.

## The live call (optional)
Needs the Claude panel and `uv` on the machine that runs the room; a GPU (NVIDIA, or an Apple chip) makes it quick. Press
🎙 Call with a plot open and allow the microphone. The browser gives one only to `127.0.0.1` or an `https` address. The first
call ever downloads the speech models (about 4 GB); a call after a break waits some twenty seconds for them to load.
- **What runs where.** The page finds where you start and stop talking (Silero VAD) and sends each stretch of speech to the
  room; there Whisper hears it (ivrit.ai's Hebrew model, and the stock one for English), a Claude session kept open for the
  whole call answers, and Kokoro speaks each sentence as it is written. All the speech models are open and run on the
  room's machine: no sound goes to any outside service. The text of what you say goes to Claude, as a typed question does.
- **Talking over it.** The sound drops when you begin, stops once it is speech, and goes on if it was a cough or its own echo;
  Claude is told how much you heard. The browser removes the answer's sound from the microphone; if it still
  interrupts itself on loudspeakers, use headphones. A pause inside a question is fine: go on before it answers.
- **The panel**: the ball stops the answer, Mute closes the microphone, and the language can be fixed when it guesses wrong. End or Esc
  ends the call. Questions and answers are saved as cards in the plot's Claude fold.
- **What Claude may do**: read the project; anything its project settings do not allow shows a card for your OK, as in the panel. Calls
  use the model picked in the ask bar, on low effort. The call is the owner's alone; the exported site has no trace of it.
- **What stays running**: `room/voice.py`, which holds the speech models (about 4 GB on the GPU, and `~/.gpu.lock`) and ends by
  itself five minutes after the last word. To stop it at once: `pkill -f room/voice.py`. Its log: `~/.cache/ceteris/voice.log`.

## The Mac app (optional)
`app/install.sh PROJECT ...` builds `Ceteris.app` and puts it in `/Applications`, for the Mac it runs on. It needs Xcode's command line tools,
`uv` and poppler. Click it and the last project's room opens in its own window, Claude panel and call included; the menu in the
title strip (or ⌘1, ⌘2, …) switches projects, and Open Folder… adds one.
- The window goes by the project's `title` (`.room/config.toml`), and by its folder's name until it has opened once. The zoom (⌘+, ⌘-, ⌘0) and
  the theme are kept for the next start, one for all projects.
- It runs one room at a time, on port 8766, from this clone: `git pull` updates the room, and `app/install.sh` the app itself
  (it asks an open Ceteris to quit and opens it again; during a call or an answer you can refuse, and nothing changes).
- Quitting, or closing the window, ends the room, a call and the speech process it started; a crash does too. While a call is on or Claude
  is answering, it asks first, as it does before a switch to another project. Nothing starts at login.
- Remove … from This List takes a project off the list only: if it is open, it stays open.
- macOS asks for the microphone at the first call, once. Signed with an Apple developer identity, if the Mac has one, it is not asked again
  after a rebuild.
- The launch token stays in memory: it is in no address, log or file.
- It opens with the last Claude SDK that worked and fetches a newer one meanwhile, so only the first start waits for that download.

## Updating
`git pull` in your clone. `CHANGELOG.md` has one line for each change that asks you to do something.

## Developing
`tools/pre-push` runs the self-tests, exports the example, and runs `tools/clean-check.sh`, which keeps personal
details out of this repository. Install it once: `ln -s ../../tools/pre-push .git/hooks/pre-push`. MIT licence.
`tools/site.sh DIR` builds a static site (`landing/`, and the example's room at `/demo/`); `--deploy` publishes it.

Comments in the code cite dated notes (`docs/plans/…`, `DECISIONS`, `docs/lessons.md`, dates such as 10-20). They are the
design notes of the project the dashboard was first built in, and they are not in this repository.
