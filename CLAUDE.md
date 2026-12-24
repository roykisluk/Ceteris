# Ceteris

Ceteris, the shared research-room engine (`room/`), its landing page (`landing/`), the made-up example (`example/`) and the Mac app
(`app/`: a window on the same page and server; `app/install.sh` puts it in `/Applications`).
Run `tools/pre-push` (all tests, plus the clean check: no personal names in files or commit messages) before every
push; it is installed as the git hook. The public site (`tools/site.sh --deploy`) is the landing page at the root and
the example room at `/demo/`.

Check copies of the Mac app always use the id `local.ceteris.check` (macOS puts it on desktop 2): launch once with `open -g`, never
activate it or move its window, quit it when done.

## Lesson log
- **2026-11-27 — data-site wording removed; example room public.** Symptom: the repo and site described where the
  results came from, unfit for a public link. Root cause: the engine was written for one project and hard-coded that
  project's folder name (the scripts behind `out/<run>/RELEASE/` figures), its script ids and labels. Fix: say
  "results" everywhere; the folder is now the config key `results_code` (default `code/results`), and that project
  sets its own folder in its `.room/config.toml`, so its 19 results figures still link their scripts (checked by an
  export). Script ids are now `results:<script>` (no project stored the old ids). Git history still holds the old
  wording (a rewrite is not decided), and the clean check does not look for it: run `git grep -il` for the old words
  by hand before a push that touches prose. Then the site was redeployed and the custom domain and the pages.dev host
  were taken out of the Access app; per-deploy `*.<project>.pages.dev` hosts stay behind the login because older
  deployments hold the old wording. Public example: the site's `/demo/`.
- **2026-11-27 — the clean check also reads unpushed commits.** A lesson entry naming the owner and the project was
  refused at push (`history:` hits). Fix: amend the unpushed commit; keep names out of this repository.
- **2026-11-27 — blurry plots in the demo.** Symptom: plot text looked soft on a 2x screen, and stayed soft after a
  fix. Root causes: PDFs were drawn at 150 dpi (960 px wide), the example's one PNG was saved at 150 dpi by `make.py`,
  and image URLs carried only the file's time, which `make.py` pins, so the browser kept the old image. Fix: `DPI = 400`
  in `pdf_png`, PNGs saved at 400 dpi in `make.py`, and image URLs now carry time, size and (for PDFs) the dpi. To check,
  screenshot with a fresh headless Chrome at `--force-device-scale-factor=2`: your own browser may show a cached copy.
  Rerunning `make.py` with a newer matplotlib also rewrites untouched figures; restore those with `git checkout`.
- **2026-12-23 — a live call in place of the browser's speech.** Symptom: Talk was turn by turn, could not be talked over, and
  did not work at all in most Chromium browsers. Root cause: `SpeechRecognition` listens for one utterance, in one language, only
  where the browser's maker runs a speech service, and is deaf while the page speaks. Fix: `room/site/app/call.js` (voice
  detection and playback), `room/call.py` (one Claude session per call), `room/voice.py` (Whisper and Kokoro; ends by itself).
  Measured from the end of speech to the first sound, over ssh to a GPU server: 2.6 to 3.1 s (0.4 silence, 0.4 upload,
  0.5 to 0.7 hearing, 1.4 Claude and voice). No framework: Pipecat, LiveKit and the like solve calls over lossy networks, and
  Claude would still be a step of our own. Not tested: a real microphone beside real loudspeakers (echo).
- **2026-12-23 — what the call's tests caught, worth keeping.** (1) The echo check compared your words with the whole answer, so
  repeating the plot's words was dropped as echo: compare only with the sentence sounding when you began. (2) Every new question
  told Claude it had been interrupted: only a turn that broke into a sounding answer says so. (3) 650 ms of silence cost
  time and still cut slow questions: 400 ms, and words that come before the answer sounds join the same question.
  (4) `torch` unpinned pulled a second CUDA set (minutes to install): 2.9.1 shares CUDA 12 with ctranslate2.
- **2026-12-23 — testing traps.** `playwright install` deletes browser builds that other tools use: set
  `PLAYWRIGHT_SKIP_BROWSER_GC=1`. `pkill -f X` over ssh kills its own shell when the command line holds X: write `[X]`-style
  patterns, alone in their ssh. WebKit ignores a `getUserMedia` put on `navigator.mediaDevices`: override the prototype. To test a
  call, feed WAVs through a `MediaStreamDestination` as the microphone.
- **2026-12-23 — looking at a project changes it.** Symptom: exporting a real project "read only" for screenshots left its
  `.room/runs.tsv` modified. Root cause: every run of the dashboard, `--export` too, records what each output was made from
  (`stale()`). To look without touching, run it on a copy of the folder, or restore the file after.
- **2026-12-24 — a web room stuck on an old version for two days.** Symptom: one of two rooms never restarted after a push and
  fell behind its project. Root cause: the room rewrites the tracked `.room/runs.tsv` as it starts, and `room-server.sh` took
  that for someone's edit and never restarted it. Fix: that one file is left out of the check and put back before the pull; any
  other edited file still holds the room back (both in `tools/room-scripts-test.sh`). The rooms of one server share the engine's
  clone, so a pushed launcher reaches a stuck room as soon as another room pulls.
- **2026-12-24 — a Mac app after all.** On 12-23 it was turned down because the page already has the microphone. That missed the cost of
  starting: a long command, a second address with a token, a room left running. Why a web view and not a launcher that opens the
  browser: the start and stop code is the same, and the token would pass through the browser's history. Tested in a `WKWebView`: the
  whole call, talking over it included, and on real loudspeakers at 31% volume the answer did not interrupt itself (cancellation took
  9 dB off its echo; without it the voice detection did not fire either, so louder sound is still open).
- **2026-12-24 — traps of the web view.** (1) `navigator.mediaDevices` is missing unless the app bundle has
  `NSMicrophoneUsageDescription`. (2) `getUserMedia` neither asks nor fails while the page is off screen: it waits. (3) A hidden page's
  timers run once a second.
- **2026-12-24 — the room hung for minutes at a start.** Symptom: `uv run --with claude-agent-sdk` sat silent, and stopping it made the next
  one start over. Root cause: the SDK is not pinned, has a new release most days, and is a 145 MB download (4 min 23 s here). Fix, in the
  app only: `app/room.sh` starts on the version noted in `~/.cache/ceteris/sdk` and fetches the newest behind it.
  A room started by hand still waits.
- **2026-12-24 — killing the room leaves the speech process.** `voice.py` has a session of its own, on purpose, so `app/room.sh` lists the
  room's whole process tree before it kills it. A speech process that another room started is not in that tree and stays.
- **2026-12-24 — asking before a quit in a SwiftUI app.** A `Window` closes before the app is asked whether it may quit, so a Cancel would
  leave an app with no window. Fix: `CloseIsQuit` sits in front of SwiftUI's own window delegate and turns every close into a quit. Call
  `NSApp.terminate` straight from there, never inside `DispatchQueue.main.async`: the quit waits in a nested run loop, and by our reading
  (not tried) the main queue would not serve the question's answer there. To test a sheet or a refused microphone, build a copy
  with its own bundle id and port, whose permission callback waits 40 s and then says `.deny`.
- **2026-12-24 — a big project looked stuck in the Mac app.** Symptom: "Loading the index…" for over a minute at every start, on a project of
  some 8,000 PDFs. Root cause: `pdftotext` ran 3,200 times, one after another, for 2,880 files (title, type, matching text and variables
  each asked for themselves), and nothing outlived the process; a program start costs far more on a Mac than on a Linux server. Fix: one
  reader for all four (`pdf_text`), its text on disk (`text.db`), `read_ahead()` with several at once, one build for all who wait
  (`index_json`), and a count on the page (`/reading`). `tools/index-cache-test.py` holds the index to the one made without the cache.
  Lesson: the example has nine plots; try a change to a start on a copy of a big project (`cp -c` copies one in seconds on a Mac).
- **2026-12-24 — a check copy taken for the real app.** Symptom: the owner's first real call went into a throwaway copy of a project. Root cause: a
  check copy of the Mac app looks just like the app, and it was brought to the front while they were at the Mac. Fix: give a check copy
  another window title, keep it behind, and quit it as soon as the look is done. A quit that comes back "User canceled" means someone is using it.
- **2026-12-24 — "remember the last mode".** Symptom: the room seemed to forget dark mode. Nothing was lost: the web view keeps its data, a choice made just
  before a quit too. Root causes: the page said light until the index had arrived (a minute, on a big project), the app's frame
  followed the system and not the page, and each address had its own memory. Fix: `theme.js` runs in the head; the app keeps the
  theme and hands it over; a cookie, which a host's ports share and a parent domain can, carries it between rooms in a browser.
  Only a page with `data-room` reads or sets the cookie, and `export()` writes none.
