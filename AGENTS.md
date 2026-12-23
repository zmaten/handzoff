# Handzoff — Agent Notes

Monorepo: a zsh engine that runs opencode agents on Jira tickets, a macOS menu
bar app on top of it, and a Raycast extension. User-facing docs: `README.md`.
Machine-specific notes belong in `AGENTS.local.md` (gitignored), not here.

| Folder | Contents | Build / check |
|---|---|---|
| `engine/` | zsh orchestrator `bin/handzoff`, `config.env.example` | `zsh -n engine/bin/handzoff` |
| `app/` | Swift menu bar app (SPM, Command Line Tools only, no Xcode) | `cd app && ./build-app.sh` |
| `tests/contract/` | Fixtures for the files the engine writes and the app reads | `tests/contract/run.sh` (`--update` after a deliberate format change) |
| `tests/engine/` | Engine smoke test: analyze → implement → test against a scratch HOME with stub `opencode`/`jarkdown` | `tests/engine/run.sh` |
| `tests/engine/properties.sh`, `app/Tests/HandzoffCoreTests/Properties.swift` | Property tests: engine and core functions checked against generated inputs (repo map read the same by engine and app, review keys, panel navigation) | run by `./test.sh`; `HANDZOFF_PROP_SEED=<n> HANDZOFF_PROP_RUNS=<n>` for a longer hunt, a failure prints its seed |
| `raycast/` | Raycast extension | `cd raycast && npm ci && npx ray build -e dist` |

Run every check with `./test.sh`. Install from a checkout with `./install.sh` (CLI symlinks `handzoff`/`hz` in
`~/.local/bin`, `Handzoff.app` in `~/Applications`). No LaunchAgent: agents
start on demand from the app, Raycast or the CLI.

**After every set of changes, reinstall and run the new version:** run
`./install.sh` (it builds, replaces the installed app and relaunches it), then
confirm the running process started after the build, for example
`ps -o lstart= -p $(pgrep -f Applications/Handzoff.app/Contents/MacOS/Handzoff)`.
A `swift build` alone leaves the old app running.

**Branches:** start all new functionality on its own branch off `main` —
`feat/<topic>` for features, `fix/<topic>` for bug fixes — and merge it back
into `main` once it is done and `./test.sh` passes. Never commit new
functionality straight to `main`.

| Data | Location (override) |
|---|---|
| Config | `~/.config/handzoff/config.env` (`HANDZOFF_CONFIG`) |
| State: `agents.json` as `{KEY: {pid, exit, files}}`, `sessions.json`, `prs.json` as `{KEY: [pull request per repo]}`, `pr-list.json` as `{mine: [...], review: [...]}`, `reviews.json` as `{REVIEW-KEY: {pull request, findings}}`, `stack-ports`, `ui_*` | `~/.local/share/handzoff/state` (`HANDZOFF_HOME`, `HANDZOFF_STATE`) |
| Clones for reviews of repositories the user has no checkout of; Jira tickets downloaded for reviews | `~/.local/share/handzoff/repos`, `~/.local/share/handzoff/review-context` |
| Isolated OpenCode session store | `~/.local/share/handzoff/opencode` |
| Ticket context | `$WORKSPACE_ROOT/.jira-context` (`HANDZOFF_CONTEXT_DIR`, `state/ui_context`) |
| jarkdown working dir (its `.env` with the Jira token, mode 600) | `~/.local/share/handzoff/jarkdown` |
| Raycast snapshot | `~/Library/Application Support/Handzoff/tickets.json` |

Engine paths must stay free of spaces — they are spliced into sandbox
profiles and Terminal command strings. All `agents.json` writes go through the
`agent_*` writer functions in the engine; the question-file shape is
`QUESTION_SHAPE`. The app resolves the same paths in
`AppPaths` (`app/Sources/HandzoffCore/Config.swift`); keep both in sync.

Architecture rules worth keeping:

- **One config, read the same way twice.** The engine sources `config.env` and
  then applies `state/ui_<name>` overrides (`_override`); the app does the same
  in `Config.load` + `EngineOverride` (`HandzoffCore/EngineSettings.swift`).
  The app keeps no second copy of these values in UserDefaults. Add a setting
  in both places and in `testEngineSettings`.
- **Nothing is hardcoded to one machine or project.** Repos come from
  `REPO_MAP` (any number of projects), read/write roots from `WORKSPACE_ROOT`,
  `AGENT_READ_DIRS`, `SANDBOX_WRITE_DIRS`, the base branch from `BASE_BRANCH`.
- **Engine entry points validate the ticket key** (`require_key`): keys reach
  the engine from the `handzoff://` URL scheme and are spliced into paths.
- **`spawn_agent` is the only place that starts opencode** and the only writer
  of an agent's pid; `launch_agent`, `launch_resume` and `resume` all go through it.
- **Pull requests go through the engine, and only on a click.** `handzoff pr`
  is the only thing that commits and pushes; `pr-fix` and `pr-review` start an
  agent that changes the worktree and stops. The forge is reached only through
  the `forge_*` functions (GitHub via `gh`), and `prs.json` is written only by
  `prs_apply`. `pr-sync` is polled by the app: it keeps its own error log and
  writes no `script-status.json`, so it cannot hide the outcome of a user action.
  In the app, `PullRequestStatus` (`HandzoffCore/PullRequests.swift`) turns the
  records into a row state; local work a pull request lacks outranks it.
  `answered` (set by the engine) means the feedback is older than the author's
  last push or reply, so the row waits on the reviewer although GitHub still
  says "changes requested". A settled ticket is pulled back onto the board
  while its pull request needs the user (`reviewPullRequests`) and returns to
  the archive afterwards. `HANDZOFF_SNAPSHOT_SHEET=<png>` (with
  `HANDZOFF_AUTOTEST=1`, optional `HANDZOFF_SNAPSHOT_SHEET_KEY`) renders the
  review sheet, which the board snapshot does not cover.
- **The PRs tab reads the forge, not the tickets.** `handzoff pr-list` runs
  three searches in one request (`forge_list_query`: written by the user,
  review requested, reviewed by the user) and writes `state/pr-list.json`,
  polled like `pr-sync` with its own error log; a failed refresh keeps the last
  lists and records why in `error`. `prs.json` stays keyed by ticket and is not
  involved. Both files share one record (`FORGE_PR_JQ`); `ListedPullRequest`
  (`HandzoffCore/PullRequestList.swift`) adds what a list needs and
  `ListedState` turns a record into a row state. Which list comes first is `PullRequestOrder`
  (UserDefaults, Settings → Pull Requests), read by the tab and `stops()` alike. The forge drops a review
  request once a review is submitted, so "the author pushed since your review"
  comes from comparing the reviewed commit with the head (`reviewedHead`), not
  from the request. Only the user's own pull requests ask for review threads:
  the forge bills each thread as a lookup. Two things in the list are
  announced, each against marks kept in UserDefaults so the first list only
  takes stock: a new request for the user's review (`announceReviewRequests`)
  and new feedback on the user's own pull requests (`announceOwnFeedback`,
  `FeedbackNews`: the later of `feedbackAt` and `lastReviewAt` grew). The
  second is the one place that announces what reviewers say, for a ticket's
  pull requests too: `reviewPullRequests` then keeps quiet about changes
  requested and comments (`feedbackIsAnnouncedFromList`) and still announces
  failing checks, conflicts, ready to merge and merged under the ticket's key.
- **An agent review is a ticket run with another key.** `handzoff review
  OWNER/REPO#N` (`cmd_review`) runs under a key shaped like a ticket key
  (`rv_acme_web-12`, lower case, so no Jira key collides) and `repos_for`
  resolves it to the checkout recorded in `state/reviews.json`. Everything
  keyed by ticket then works unchanged: `spawn_agent`, sessions, `pause`,
  `tui`; `rm-worktrees` discards the review. The worktree is detached at
  `refs/handzoff/review/<key>`, fetched from `pull/N/head`, in the user's clone
  (`review_own_clone`: a mapped repository or one under the workspace root
  whose origin matches), else in a blobless clone under `repos/`. A blobless
  clone fetches file contents on first read and the sandbox forbids that, so
  the diff is read once before the agent starts. The agent writes
  `<key>-findings.json`; `review_findings` normalises it into `reviews.json`
  and the app never reads the agent's file. The linked Jira ticket is
  downloaded to `review-context/`, never to `CONTEXT_DIR`, where every folder
  is a ticket `handzoff run` starts work on. Refused unless the repository is
  private or the author belongs to it (`REVIEW_ANY_AUTHOR=1` lifts that): the
  worktree is the author's, including its `AGENTS.md` and `opencode.json`. Its sandbox
  allows only `~/Library/Caches` and `~/Library/Developer` of `~/Library`, and a
  pull request with a symbolic link where the engine writes its own files is
  refused (`review_planted_links`).
  In the app a review key must stay out of
  everything that asks Jira (`ReviewKey.isReview`); `AgentReview.state`
  (`HandzoffCore/Reviews.swift`) turns record, agent entry and the pull
  request's head into what the row shows.
- **Findings reach the forge only on a click, and only as a draft.**
  `handzoff review-post KEY [indexes] [no-summary]` (`cmd_review_post`, the
  sheet's "Post as draft review") creates a pending review: no `event`, so
  nothing is submitted and only the user sees it. The forge rejects a whole
  review for one comment on a line outside the diff, so `REVIEW_POST_JQ`
  checks every finding against the forge's own patches (`forge_pr_patches`;
  added and context lines of the new file) and moves the rest into the
  review's text. It refuses when the head moved since the review and when the
  user already has a pending review (the forge allows one). The app names
  findings by their index in `findings.comments`. `DRY_RUN=1` reads the forge
  and prints the request without sending it.
- **Approving is submitted, so it asks first.** `handzoff approve
  OWNER/REPO#N HEAD` (`cmd_approve`) approves at the head the row showed and
  refuses when the author pushed since or the user has a pending review. The
  row offers it (`ListedPullRequest.offersApproval`: review requested, asked
  again, or updated since the user's review; never a draft) behind a
  confirmation in the panel; a refresh of `pr-list` follows.
- **The keyboard reads the list, it does not own one.** Keys in the panel come
  from a local event monitor (`PanelKeyboard`), not SwiftUI focus: rows are not
  focusable, and the search field keeps every key it needs for typing.
  `PanelView.stops()` lists what the cursor can rest on from the same helpers
  the views draw with (`shownGroups`, `boardMatches`, `placeholder`); a new
  kind of row needs a stop there, its `.id`, and a `CursorHighlight`. Section
  headers (collapse/expand) are not stops. The panel opens on the tab it
  showed last (UserDefaults `panel.lastTab`) with the cursor on the tab bar.
  A printable key typed outside the search field (`PanelKey.type`) makes the
  field first responder and passes the press on to it.
  Movement is `PanelNavigation` (`HandzoffCore`, tested). A ticket row runs its
  own action when `activation` changes, so menus and confirmations use the
  row's installed state. The global shortcut is a Carbon hot key
  (`GlobalHotKey`, no Accessibility permission), stored in UserDefaults
  (`GlobalShortcut.key`) and not registered by the autotest or the demo.
  Where the panel opens is `PanelPlacement` (UserDefaults, Settings →
  Appearance): by default the shortcut centres it on the pointer's screen and
  a click (or anything else) drops it under the icon; the top edge stays put
  as the list resizes.
- **Generated ticket files** (analysis, summary, test report, question) are
  located through `TicketArtifact` in the app — central context copy first,
  then worktree copies. Pure logic lives in `HandzoffCore` so it is testable;
  `Store` holds UI state and orchestration only.

- **The demo is the real panel with nothing behind it.** `handzoff demo` runs
  before any config is read. It starts a copy of the app's binary from a scratch
  directory (outside its bundle the copy has its own preferences and no
  `handzoff://` scheme) with `HANDZOFF_DEMO=live`, a scratch `HANDZOFF_HOME` and
  `HANDZOFF_CLI=/usr/bin/true`. `Store.liveDemo` switches refreshes and agent
  starts off; `Store.demoStory(step:)` is the board, shared with the README
  GIF (`app/demo.sh`), and `DemoBanner` steps through it. A new way for the app
  to reach outside (a file it writes, a page it opens) needs a look at what it
  does there.

## Gotchas (do not relearn the hard way)

- Headless `opencode run` breaks with desktop-app env: unset
  `OPENCODE_SERVER_USERNAME/PASSWORD`, use isolated `OPENCODE_DB` under `~/.local/share/handzoff/opencode`
- **The isolated data dir only auto-registers built-in providers** (opencode,
  nvidia, cloudflare). Custom providers the desktop registers
  are NOT loaded by a headless run, so their models vanish from `opencode models`
  AND the app's picker. Fix: declare them as a `provider.*` block in
  `~/.config/opencode/opencode.jsonc` (global, read by both the picker and agents).
- `external_directory`/`doom_loop` permissions default to ask → headless
  auto-rejects; every worktree gets a pre-authorizing `opencode.json`
- Free models can fail silently (banner-only output, exit 0, no files changed)
  when quota is exhausted — check `state/agents.json` for quick exit+0 files
- **SwiftUI/macOS 26:** MenuBarExtra and popover-hosted views crashed with
  `AttributeGraph: cycle detected` when views were inserted/removed during
  layout or self-animated. The app shell is now NSStatusItem + a borderless
  NSPanel (`KeyablePanel` in `app/Sources/HandzoffApp/main.swift`), and in it
  row `.help()` tooltips and the running-row shimmer (an explicit
  `withAnimation(...repeatForever)` on row state) run without crashes; the
  autotest churn passes with them. Rules that still hold: toggle
  opacity/frame instead of conditionally inserting views inside rows; no
  `Text(_, style: .time)` (self-updating). Run the churn harness
  (`HANDZOFF_AUTOTEST=1`, exits 0 after 30 state updates) after adding any
  new animation or tooltip to a row.
- **Git reads `info/exclude` from the repository, not from a linked worktree's
  git dir.** handzoff's own files are ignored through
  `git rev-parse --git-path info/exclude` (`exclude_own_files`). Do not name
  ignored paths in an exclude pathspec: `git add` then fails with "paths are
  ignored".
- **A function that ends in `[[ … ]] && cmd` returns 1 when the test is false,**
  and under `set -e` that kills the script at the call site. End such
  functions with `return 0` or use `if`.
- **An app that vanishes a few minutes after an install was killed, not
  crashed.** `open` passes its environment on, so an app relaunched from a
  coding agent's shell carried that session's markers (`T3CODE_THREAD_ID`), and
  the agent's host stopped it as a leftover process when the session ended: no
  crash report, and `log show` has launchd's "exited due to SIGKILL | sent by
  …". `install.sh` therefore launches with `env -i`. Check that line before
  suspecting the code (`/usr/bin/log`: zsh has a `log` builtin).
- **The linker stamps the deployment target (13.0) as the SDK version**
  unless told otherwise, and macOS then runs the app in compatibility mode:
  no Liquid Glass toolbars or controls, no scroll edge blur. `build-app.sh`
  passes the real SDK (`-platform_version macos 13.0 $(xcrun --show-sdk-version)`);
  check with `otool -l … | grep -A4 LC_BUILD_VERSION`.
- `build-app.sh` aborts silently on compile errors — always confirm the
  "built:" line before launching
- `UNUserNotificationCenter` requires a bundle; bare SPM binary must guard
- **PATH when app-launched:** the app spawns the script with the app's minimal
  environment — the script pins PATH itself (opencode etc. live in ~/.opencode/bin)
 - **Ticket context** (MD + attachments + analysis + summaries) lives in
   `CONTEXT_DIR` (default `$WORKSPACE_ROOT/.jira-context`). Overridable via
   `state/ui_context` from the app's settings gear or `HANDZOFF_CONTEXT_DIR`.
   NOT inside any repo;
   copied into the primary worktree per agent run.
 - **Workspace root:** all repos live under one configurable `WORKSPACE_ROOT`
   (default `~/src`; app Settings writes `state/ui_workspace_root`).
   `REPO_MAP[PROJ]` values are repo directory NAMES under the root (absolute
   paths also accepted). Context defaults under the root too.
 - **Settings is a regular window** (`SettingsWindow`, gear / ⌘,), not a
   sheet: it outlives the panel, which closes when it opens (the panel floats
   above normal windows). Laid out like System Settings: a `NavigationSplitView`
   with a searchable sidebar, and the title plus Revert/Save bridged into the
   window toolbar (`sceneBridgingOptions`). Edits live in a `SettingsModel` draft until Save;
   closing with unsaved changes asks. Panel opacity and the global shortcut
   apply at once. `open handzoff://settings` opens it (Raycast, or a live
   check with `screencapture -l`). `open -a ~/Applications/Handzoff.app handzoff://menu`
   pops up the status item's right-click menu (`StatusMenu.swift`) for the same
   kind of check; plain `open` may route the URL to another checkout's build. `HANDZOFF_SNAPSHOT_SETTINGS=<png>` (autotest) renders every
   pane as `<png-base>-<pane>.png`; `HANDZOFF_SNAPSHOT_SETTINGS_PANE` picks one.
 - **Settings panes** (`SettingsPane`, grouped in the sidebar): General,
   Accounts, Notifications, Keyboard | Board, Repositories | Agents, Testing,
   Pull Requests. Engine variables the app only passes through (PR, review,
   test stack, sandbox, base branch) live in `SettingsDraft.passThrough`;
   `EngineOverride.engineDefault` mirrors the engine's `${VAR:-default}` so
   saving an untouched value leaves no override, and folder lists are
   stored expanded (`Config.folderList`: the engine expands only `~`). A new
   one needs its name in the engine's `_override` loop too (the core test
   reads that loop). Accounts are per tracker (`WorkTracker`, Jira today; a
   new tracker is a new case) and are written to `JIRA_CREDS_FILE`
   (`EnvFile`, mode 600), never to `config.env`. Notifications have one
   switch per `NotificationKind` (UserDefaults `notify.<kind>`), checked in
   `Notifier`.
 - **App Settings overrides:** the app's Settings window edits every config
   var (workspace root, context dir, MAX_PARALLEL, POLL_INTERVAL,
   AGENT/ANALYZE/TEST_PROMPT, the whole REPO_MAP as `PROJECT=repoA,repoB`
   lines) and persists each to `state/ui_<NAME>`; the script applies those
   after config.env, so overrides win. Saving a value equal to config.env
   removes its override file. If you edit config.env and see no effect, check
   for a `state/ui_*` file that still differs.
- **Cross-repo writes:** tool-level `edit` permissions don't cover bash
  (`echo >>` bypasses them), so every agent launch wraps opencode in
  `sandbox-exec` (`.sandbox.sb` per worktree): reads anywhere, writes
  confined to the ticket's worktrees + caches/tmpdirs (`SANDBOX_WRITE_DIRS`
  adds toolchain caches). The profile is rewritten on every launch.
 - **Scoped worktree creation:** the analyze phase writes `$KEY-repos.txt`
   (repo paths needing source changes). Implement/test launches create worktrees
   only in those repos (primary always). Without that file (no analysis yet) the
   fallback is all mapped repos. Existing tickets need re-analysis to scope.
- **AGENTS.md / skills are NOT auto-loaded in worktrees:** opencode loads
  AGENTS.md from the project root (cwd) and a worktree is its own root, but the
  repo AGENTS.md files are untracked so they never land in a fresh worktree.
  Every launch appends a prompt pointer to each repo's AGENTS.md plus
  `$WORKSPACE_ROOT/AGENTS.md` and `$WORKSPACE_ROOT/.agents/skills/` when they exist.


## TODO / Decisions log

DONE:
- ✅ Release pipeline: `git tag vX.Y.Z && release.sh` → versioned artifact in
  `releases/<tag>/` (app + install.sh + zip). install.sh backs up app + data,
  strips quarantine, installs to ~/Applications, relaunches. The app registers its own login item (`LoginItem`, SMAppService)
  on first launch; installers leave login items alone (an item an older
  install added through System Events is the same entry, and it would be
  wiped on every reinstall).
  App icon: `app/Icon/handzoff-source.svg` → `swift run -c release icon-gen`
  → `app/build/AppIcon.icns` (see `app/Icon/README.md`).
 - ✅ Model switched back to `opencode/x-preview-f-free` (quota reset confirmed)
 - ✅ Model picker in panel footer persists `AGENT_MODEL=<model>` into the
   credentials `.env` (see `JIRA_CREDS_FILE` in config.env); the script sources
   it before config.env, so it wins over config.env's default for new runs.
   config.env's `AGENT_MODEL` is a fallback only.
- ✅ Analyze (doc.text.magnifyingglass) and Implement (hammer.fill) buttons;
  backed by `handzoff analyze|implement KEY` (analyze writes
  `$KEY-analysis.md`, no code changes)
- ✅ Action buttons reveal on hover via opacity (static view tree), done-toggle
  sits left of Status
- ✅ New-ticket detection on poll → notification with Analyze action button;
  unanalyzed tickets show blue "NEW" badge until analyzed/done
- ✅ Pause/resume: `handzoff pause|resume KEY` sends SIGSTOP/SIGCONT to the
  agent process tree (`state/agents.json` gains `paused: true`). A long freeze
  can kill the in-flight LLM stream on resume — the agent then errors out and
  the usual retry path applies. Paused agents don't consume MAX_PARALLEL slots.
- ✅ Implementation summaries: the implement prompt instructs the agent to
  write `$KEY-summary.md` in the worktree root; at agent exit it is copied to
  `$CONTEXT_DIR/$KEY-summary.md` and added to the worktree-local git exclude
  so it never lands in a PR. The app shows it in the needs-review sheet.
  Both `$KEY-analysis.md` and `$KEY-summary.md` get a footer appended at agent
  exit: `*Generated with: <model> on <timestamp>*` (uses AGENT_MODEL). Re-runs
  append another footer line.

- ✅ Pause/resume is kill-and-continue (SIGSTOP wedges in-flight LLM streams).
  `pause` = graceful TERM (session persisted); `resume` = `opencode run --continue`
  in the worktree. `record_agent_finish` skips TERM-triggered exits while paused;
  `ensure_worktree_config` regenerates missing sandbox/opencode.json.
- ✅ Testing phase: `handzoff test KEY` (UI: testtube button / "Run tests") launches
  a mode=test agent with TEST_PROMPT — runs unit tests unless the implementation
  summary already covered them, Playwright screenshots for frontend repos, curl
  for backend; writes `$KEY-test-report.md`; errorPhase=testing so retry re-runs tests.

- ✅ Test stack: `TEST_STACK_UP`/`TEST_STACK_DOWN` (config.env) run outside the
  sandbox around every test run (`stack_up`/`stack_down` in the engine, called
  from `spawn_agent`). Per-ticket port from `TEST_STACK_PORT_FIRST..LAST`,
  reserved in `state/stack-ports`; `STACK:` lines of the up output go into the
  prompt. Kept while paused, torn down on finish, `rm-worktrees`, `archive` and
  `handzoff stack-down KEY`. The engine stays generic; project glue (e.g. the
  Flowio Deploykit stack) lives in the user's config dir.

- ✅ Pull requests: `handzoff pr KEY` (review sheet: "Draft PR", or "Open PR" with `PR_DRAFT=0`)
  commits, pushes and opens a draft per changed repo; `pr-sync` follows checks,
  reviews and merges into `state/prs.json` (rows: in review / blocked / needs
  you; merged settles the ticket and removes clean worktrees); `pr-fix` and
  `pr-review` hand failing checks and review threads to the agent. Click-only:
  agents never push. Settings: `PR_TITLE`, `PR_TEXT` (agent-drafted `KEY-pr-title.txt` + `KEY-pr-body.md`, `pr-draft KEY` for tickets without them; `ticket`: Jira title + summary; `PR_TEXT_SKILL` names a writing guide the agent follows, its folder added to the read roots), `PR_DRAFT`, `PR_JIRA_LINK`,
  `PR_JIRA_STATUS`, `PR_CLEANUP_MERGED`, `PR_FIX_PROMPT`, `PR_REVIEW_PROMPT`
  (Settings → Pull Requests).

- ✅ PRs tab, phase 1: `handzoff pr-list` → `state/pr-list.json`; the tab lists
  pull requests to review and the user's own, each led by what needs the user;
  a row opens the pull request, its chip finds the ticket; a new review request
  is announced. `PR_LIST_FILTER` narrows the search (Settings → Pull Requests).

- ✅ PRs tab, agent review: `handzoff review OWNER/REPO#N` → `state/reviews.json`;
  a row to review has a sparkles button, a chip with the findings count once
  the agent is done, and a sheet with verdict, summary and findings by file
  ("Copy as Markdown" hands them to the user's own review). Findings from
  before the author's last push are marked and offer a new run. A review is
  discarded when its pull request closes (`reviews_cleanup`, after `pr-list`).
  `REVIEW_PROMPT`, `REVIEW_ANY_AUTHOR` (Settings → Pull Requests).
  `HANDZOFF_SNAPSHOT_SHEET_KEY=rv_acme_api-13` renders the findings sheet
  (`rv_acme_web-16`: its posted state).
- ✅ PRs tab, posting a review: the sheet has a checkbox per finding and for
  the summary; "Post as draft review" runs `handzoff review-post` and records
  `posted` in `reviews.json`; "Finish on GitHub" opens the pull request's diff,
  where the draft is submitted.

- ✅ Keyboard: `⌃⌥H` (Settings → Keyboard) shows and hides the panel; arrows
  walk search → tabs → rows → a row's actions, Return runs the selection,
  `⌘1`–`⌘4` switch tabs, Escape clears the search and then closes. The
  autotest walks the cursor while rows churn; `HANDZOFF_SNAPSHOT_CURSOR=<stop>[:<slot>]`
  puts it in the snapshot.

BACKLOG:
- PRs tab, agent review, next steps: after a push, review only the new range
  in the same session instead of starting over; add findings to a pending
  review the user already has instead of refusing; edit a finding's text in
  the sheet before posting. Then: adopting an own pull request without a
  ticket, the filter and the review settings in the Settings window, Raycast.
- Pull requests, next steps: post the agent's reply notes to the review
  threads; rebase on conflicts; opt-in automatic fix rounds with a cap; the PR
  settings in the Settings window
- Brainstorm making the product universal — Windows support, work-management
  tools beyond Jira, monetization options
- Re-attempt richer hover styling (accent highlight) incrementally, verifying
  each step against the autotest harness (`HANDZOFF_AUTOTEST=1`)
