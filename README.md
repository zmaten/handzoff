<p align="center">
  <img src="app/Icon/logo.png" alt="Handzoff logo: two raised hands" width="256" height="256">
</p>

# Handzoff

Hand your Jira tickets to coding agents, and keep an eye on them from the
macOS menu bar.

Handzoff downloads a ticket (description and attachments), gives it its own
git worktree and branch, and runs an [OpenCode](https://opencode.ai) agent on
it in three steps you start with one click: **Analyze**, **Implement**,
**Run tests**. The menu bar panel shows which tickets are running, which
failed, and which wait for you: a change to review, or a question the agent
stopped on. When the change is good, one click opens a draft pull request,
and Handzoff follows its checks and reviews until it merges.

It also helps with other people's pull requests: an agent can review one for
you first, and post its findings to GitHub as a draft review only you see.

<p align="center">
  <img src="docs/screenshots/demo.gif" alt="One ticket from new to merged: analyzed, implemented, a question answered, tested, published as a draft pull request, approved and merged, while two other tickets run beside it" width="600">
</p>

**Try it before setting anything up.** Once it is [installed](#install),
`handzoff demo` opens the real panel on a made-up board and walks one ticket
from new to merged. It needs no Jira, no OpenCode and no config, and it reads
and writes nothing of yours.

## Contents

- [Why it is safe to leave running](#why-it-is-safe-to-leave-running)
- [Install](#install) · [First run](#first-run) · [Connect a model](#connect-a-model)
- [The panel](#the-panel) · [Working a ticket](#working-a-ticket) · [Pull requests](#pull-requests) · [Reviewing other people's pull requests](#reviewing-other-peoples-pull-requests)
- [Notifications](#notifications) · [Keyboard](#keyboard) · [Raycast](#raycast) · [Command line](#command-line)
- [Configuration](#configuration) · [What agents can touch](#what-agents-can-touch) · [Where things live](#where-things-live)
- [Troubleshooting](#troubleshooting) · [Update and uninstall](#update-and-uninstall) · [Develop](#develop)

## Why it is safe to leave running

- **Nothing starts on its own.** The app starts an agent only when you click.
  The CLI starts agents in bulk only when you ask it to
  ([`run`](#command-line)).
- **Agents write only where the sandbox allows.** Each one runs in the macOS
  sandbox: it can read your code, but it can write only to the ticket's
  worktrees, temp and cache directories, and `~/Library`
  ([details](#what-agents-can-touch)).
- **Handzoff never commits or pushes on its own.** Publishing is a button,
  and the pull request opens as a draft by default.
- **An agent asks instead of guessing.** When it reaches a decision that is
  yours, it stops and the question lands in your Inbox.
- **Any model.** Agents run on OpenCode: Claude, OpenAI, or any other provider
  you connect.
- **All of it is local.** A zsh script and a native menu bar app: no server,
  no account, no telemetry. Your Jira token stays in a file only you can read.

## Install

You need macOS 13 or later, the Xcode Command Line Tools
(`xcode-select --install`), and a Jira Cloud site with an
[API token](https://id.atlassian.com/manage-profile/security/api-tokens).

```sh
git clone https://github.com/zmaten/handzoff.git && cd handzoff
./install.sh
```

The installer:

- offers to install what is missing: [OpenCode](https://opencode.ai) (into
  `~/.opencode/bin`), `jq` (Homebrew) and
  [jarkdown](https://pypi.org/project/jarkdown/) (pipx), which exports a
  ticket to markdown;
- on a first install, asks you to connect OpenCode to a model provider
  (`opencode auth login`, see [Connect a model](#connect-a-model));
- links `handzoff` and its short alias `hz` into `~/.local/bin`;
- builds `Handzoff.app` into `~/Applications` and starts it (it opens at
  login from then on; right-click the menu bar icon to switch that off);
- creates `~/.config/handzoff/credentials.env` and `config.env` for you to
  fill in.

`HANDZOFF_INSTALL_DEPS=yes` answers every install question with yes, `=no`
skips them. `HANDZOFF_NO_APP=1 ./install.sh` installs only the CLI.

Optional extras:

| Tool | For |
|---|---|
| [GitHub CLI](https://cli.github.com) (`brew install gh`, then `gh auth login`) | Pull requests, the PRs tab, agent reviews |
| `pandoc` | **Copy analysis for Jira**: without it the menu item copies nothing |

### With Homebrew

The same without a checkout:

```sh
brew tap zmaten/handzoff https://github.com/zmaten/handzoff
brew install --HEAD handzoff
handzoff demo     # a look at the app on a made-up board; needs no setup
handzoff-setup    # the installer above, with the app already built
```

## First run

1. **Jira login.** In Settings → Accounts (`⌘,` in the panel), or in
   `~/.config/handzoff/credentials.env`, set your Jira domain
   (`your-company.atlassian.net`), email and API token.
2. **Your repositories.** In `~/.config/handzoff/config.env`, set the folder
   your repos live in and which repos belong to which Jira project:

   ```sh
   WORKSPACE_ROOT="$HOME/src"
   REPO_MAP[PROJ]="backend,frontend"   # PROJ-123 → ~/src/backend (primary), ~/src/frontend
   ```

   Add as many projects as you like. Settings → Repositories edits the same
   values.
3. **Ignore the worktrees.** Add `.worktrees/` to the `.gitignore` of each
   mapped repo. Ticket worktrees live in `<repo>/.worktrees/<KEY>`.
4. **Check the setup:**

   ```sh
   handzoff check
   ```

   It checks the dependencies, the Jira login, the repo map, and that OpenCode
   offers the model agents run with.

## Connect a model

Agents run through OpenCode, so connect a provider with `opencode auth login`
and pick a model in the panel footer. The picker saves it as `AGENT_MODEL` in
`credentials.env`.

| You have | Run | Then pick |
|---|---|---|
| A Claude plan (Pro, Max, Team) | `opencode auth login "Claude Agent"` (needs Claude Code) | `claude-agent/sonnet` |
| A ChatGPT plan | `opencode auth login`, **OpenAI**, **Sign in with ChatGPT** | `openai/<model>` |
| An Anthropic or OpenAI API key | `opencode auth login`, **Anthropic** or **OpenAI** | `anthropic/<model>`, `openai/<model>` |
| Nothing yet | — | the default, `opencode/deepseek-v4.1-flash-free` |

Step-by-step setup for each provider, Azure, effort levels, and why a provider
can be missing from the picker: [docs/models.md](docs/models.md).

## The panel

Click the hands in the menu bar, or press `⌃⌥H` from anywhere.

<table>
  <tr>
    <td width="33%"><img src="docs/screenshots/inbox.png" alt="The Inbox tab: only the tickets waiting on you"></td>
    <td width="33%"><img src="docs/screenshots/board.png" alt="The Board tab: tickets grouped into Needs you, In review, Running and Not started"></td>
    <td width="33%"><img src="docs/screenshots/prs.png" alt="The PRs tab: pull requests to review and your own, each list led by what needs you"></td>
  </tr>
  <tr>
    <td align="center"><b>Inbox</b></td>
    <td align="center"><b>Board</b></td>
    <td align="center"><b>PRs</b></td>
  </tr>
</table>

| Tab | What it lists |
|---|---|
| **Inbox** | Only what waits on you: a question, an analysis or a change to review, a failed or inconclusive run, a paused agent, a pull request that is blocked or needs you |
| **Board** | Every ticket of your board sections, grouped by what its agent is doing |
| **PRs** | Open pull requests waiting for your review or already reviewed by you, and your own, across every repository your GitHub login can see |
| **Archive** | Settled tickets: done in Jira, merged, or settled by you |

The board's sections are JQL queries you edit in Settings; a ticket can show
up in more than one. The search field filters the panel; press Return, or
the magnifier with a plus that appears as you type, to search Jira and add
any ticket to the board.

The menu bar icon shows how things stand without opening the panel:

<p align="center">
  <img src="docs/screenshots/menubar.png" alt="The menu bar hands in four states: white or black when quiet, blue while agents run, glowing purple when something needs you, red when a run failed">
</p>

Right-click (or ⌃-click) the icon for the app menu: how many agents run, pause
or resume them all, refresh now, open your tickets in Jira, your pull requests
on GitHub or the state folder, Settings, Open at Login, About, Check for
Updates, and Quit. Agents keep running after Handzoff quits.

## Working a ticket

Hover a row for its buttons. Right-click it for every action; `…` holds the
less frequent ones.

| Step | What the agent does | What it leaves |
|---|---|---|
| **Analyze** | Reads the ticket and the code. Changes nothing | `KEY-analysis.md`, and the list of repos the change needs |
| **Implement** | Makes the change in the ticket's worktrees | Uncommitted changes, `KEY-summary.md` |
| **Run tests** | Runs the tests and checks the result | `KEY-test-report.md` with a PASS, FAIL or INCONCLUSIVE verdict |
| **Prompt…** | Follows a free-form instruction of yours | Whatever you asked for |

Each ticket gets a branch named after its Jira type: `fix/<KEY>` for bugs,
`feat/<KEY>` for the rest. Worktrees are created only in the repos the
analysis names; without an analysis, in every repo mapped to the project.

**When an agent asks.** If it cannot decide something on its own, it stops,
and the row moves to the Inbox. Click it, answer, and the same session
resumes.

**Analysis workitems.** A ticket of the Jira type *Analysis* gets only
**Analyze**: the agent writes a brief for a follow-up ticket instead of code.
**Copy analysis for Jira** puts it on the clipboard, formatted for a Jira
comment.

**The rest of the row.** The state icon's button pauses, resumes, retries,
or starts the next step. The `…` menu opens the analysis, summary, test report or agent log; opens the
worktree in VS Code, Finder, OpenCode or T3 Code; continues the agent's
session in a terminal or shows its transcript; and has the housekeeping
(the last two under **Maintenance**):

| Action | Effect |
|---|---|
| **Settle** / **Unsettle** | Move the ticket to the Archive, or back |
| **Snooze** | Hide it for an hour, until tomorrow or for a week |
| **Re-fetch ticket context** | Download the ticket from Jira again |
| **Delete worktrees…** | Remove the ticket's worktrees; branches stay |

A ticket also settles by itself when its Jira status is done, or is one of
the statuses you list under Settings → Board.

**Tests against running services.** Set the stack's up and down commands in
Settings → Testing (`TEST_STACK_UP`, `TEST_STACK_DOWN`), and Handzoff starts the stack before each test run, on a
port of its own per ticket, tells the agent where it is, and takes it down
afterwards. The stack commands run outside the sandbox, so the agent never
needs Docker or credentials. See the comments in `engine/config.env.example`.

## Pull requests

Click a row that is ready for review: the sheet shows the agent's summary, the
changed files and a title you can edit. **Draft PR** (**Open PR** with drafts
switched off) commits the changes, pushes the ticket branch and opens one pull
request per changed repository. The agent drafts its title and description for reviewers while
implementing; for a ticket implemented without them, **Draft with the agent**
writes them, and until then the ticket title and the summary are used;
`PR_TEXT_SKILL` (Settings → Pull Requests → Writing guide) points the agent at
a skill of your own (a `SKILL.md` or its folder) to write them by. It also
adds the pull
request to the Jira ticket as a link, and moves the ticket to
`PR_JIRA_STATUS` when you set one. You can also review the worktree and commit
and push yourself; a bare `git push` in a ticket worktree publishes only the
ticket's own branch.

Handzoff then follows the pull request:

| Row says | Meaning | What you can do |
|---|---|---|
| In review | Checks are running, or reviewers have not answered | Nothing; it stays out of the Inbox |
| In review, "waiting for another look" | You pushed or replied after the feedback | Nothing; the reviewer is next |
| Pull request blocked | Checks fail, or the branch conflicts | **Fix failing checks** hands the failing logs to the agent |
| Pull request needs you | Changes requested, or open comments | **Address review comments** hands the open threads to the agent |
| Pull request needs you, "ready to merge" | Approved, checks pass | Merge it on GitHub |
| Changes ready | The agent changed the worktree after the pull request opened | Review, then **Push changes to the pull request** |

The agent's follow-up changes stay in the worktree until you push them from
the sheet. A pull request you opened by hand for a ticket branch is picked up
too. When every pull request of a ticket has merged, the ticket settles, and
worktrees that hold nothing else are removed (branches stay). A settled
ticket comes back to the board while its pull request needs you.

The title and description, draft mode (off opens pull requests ready for
review) and the Jira steps are in Settings → Pull Requests.

## Reviewing other people's pull requests

The **PRs** tab lists every open pull request waiting for your review and
every one you wrote, each list led by what needs you. A review waits for you
when it was requested, requested again, or when the author pushed after your
last review. Click a row to open it in the browser, or its ticket chip to find
the ticket. Labels show as coloured dots; hover for their names (the first
ten). The search finds labels too. `PR_LIST_FILTER` narrows the lists, for
example `org:acme`.

**Let an agent read it first.** Hover a row and click the sparkles button
(or run `handzoff review OWNER/REPO#NUMBER`). The agent reads the pull request
at its head commit, with the Jira ticket it names, and writes down what it
finds. The row then shows a chip with the number of findings; click it for
the verdict, the summary and each finding with its file and line.

| Row shows | Meaning |
|---|---|
| "Agent is reviewing" | The agent is reading |
| A chip, "3 findings" | Done; red for a blocker, orange for a major finding |
| A dimmed chip with a clock | The author pushed since; hover the row to review again |
| "Agent review failed" | Hover for the reason, click to try again |
| "Your review is not submitted" | The draft is on GitHub and waits for you |

**Post it as a draft.** Untick what you disagree with, then **Post as draft
review**. The ticked findings become a pending review on GitHub: comments on
their lines, and findings without a line in the diff as notes in the review's
text. Only you see a pending review. **Finish on GitHub** opens the pull
request, where you edit it, choose approve or request changes, and submit.
Nothing reaches the author before that. **Copy as Markdown** gives you the
findings as text instead.

**Approve.** When you have read enough, hover the row and click the green
checkmark, or choose **Approve…** from its menu. After you confirm, the
approval is submitted at once, for the commit the row shows. It is refused
when the author pushed since or when you have a draft review there.

The agent works in a checkout of its own: next to your ticket worktrees when
you have the repository cloned, otherwise in a clone under
`~/.local/share/handzoff/repos`. The review is removed once the pull request
closes; **Discard** removes it sooner. An agent reads and may run what a pull
request contains, so in a public repository pull requests by authors outside
the repository's team are refused; Settings → Pull Requests can lift that
(`REVIEW_ANY_AUTHOR`).

## Notifications

macOS asks once for permission. Clicking a notification opens the right
place (a new ticket's acts only through its button):

| When | Buttons |
|---|---|
| A new ticket shows up on your board | **Analyze** |
| An agent finishes or fails | **Show** |
| A ticket's pull request merges, fails its checks, conflicts or is ready to merge | **Open** |
| A pull request newly asks for your review | **Open** |
| New feedback on a pull request of yours | **Open** |
| An agent review is done | **Show review**, **Open PR** |

The pull request notifications also cover what happened while the app was
not running. Settings → Notifications turns each kind on or off.

## Keyboard

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/keys/control-option-h-dark.svg">
    <img src="docs/keys/control-option-h-light.svg" alt="Control + Option + H" width="300">
  </picture>
</p>

`⌃⌥H` (Control + Option + H) shows the panel from anywhere, opened on the tab
you looked at last with the tab bar selected; press it again to hide it. Settings → Keyboard changes the shortcut
or turns it off. The shortcut opens the panel in the middle of the screen with
the pointer, a click on the menu bar icon opens it under the icon; Settings →
General → Panel position pins it to either place.

| Key | In the panel |
|---|---|
| `↑` `↓` | Move through the search field, the tabs, then the rows and fold toggles. Section headers are for the mouse |
| `←` `→` | On the tabs: switch tab. On a row: walk its buttons; left of the row is the state icon's action |
| `↩` or space | Run what is selected. On `…` it opens the row's menu |
| `/` or `⌘F` | Go to search. Typing any letter outside the search field starts a search with it |
| `⌘1`–`⌘4` | Inbox, Board, PRs, Archive |
| `⌘K` `⌘R` `⌘,` | Command palette, refresh, Settings |
| `esc` | Clear the search, then close the panel |

## Raycast

The `raycast/` extension adds a **Search Tickets** command with the same
actions as a row: analyze, implement, answer, pause, open, settle, snooze and
more. It reads the board the app saves, so the app must be running. It is
not in the Raycast Store; install it from the checkout:

```sh
cd raycast && npm ci && npx ray develop
```

## Command line

The engine is the `handzoff` CLI (alias `hz`). The app starts every agent,
pull request and review through it; it reads Jira itself for the board and
the search, and keeps settle, snooze and the board sections to itself.
`handzoff help` lists the commands.

| Group | Commands |
|---|---|
| Setup | `check`, `demo`, `help` |
| Tickets | `fetch`, `refetch KEY`, `run`, `watch`, `retry KEY` |
| Agents | `analyze KEY`, `implement KEY`, `test KEY`, `prompt KEY TEXT`, `answer KEY TEXT`, `pause KEY`, `resume KEY` |
| Sessions | `tui KEY`, `continue KEY`, `history KEY`, `session KEY`, `html KEY` |
| Pull requests | `pr KEY [TITLE]`, `pr-title KEY`, `pr-sync [KEY]`, `pr-fix KEY`, `pr-review KEY`, `pr-list` |
| Reviews | `review OWNER/REPO#N`, `review-post KEY [all\|none\|0,2,5] [no-summary]`, `approve OWNER/REPO#N SHA` |
| Worktrees | `rm-worktrees KEY`, `stack-down KEY`, `archive KEY`, `unarchive KEY`, `dedupe-all` |

**Run without the app.** `handzoff run` downloads every ticket matched by
`UI_JQL` in `config.env` (all your open tickets by default), then starts an
**Implement** agent for each downloaded ticket not implemented yet, up to
`MAX_PARALLEL` at once. That includes tickets you only analyzed in the app.
`handzoff watch` repeats it every `POLL_INTERVAL` seconds. Try it with
`DRY_RUN=1` first: in front of a command that changes something, it prints
what would happen and changes nothing. `handzoff` with no command prints the
help, and `handzoff retry KEY` starts that one ticket again.

A review has a key of its own, `rv_<owner>_<repo>-<N>`, with every other
character turned into `_`: the review of `acme/web#12` is `rv_acme_web-12`. Commands that take a ticket key accept it,
for example `DRY_RUN=1 handzoff review-post rv_acme_web-12`. `approve` takes
the head commit you reviewed, so it never approves a push you have not seen.

## Configuration

Three places hold settings:

| File | Holds | Wins over |
|---|---|---|
| `~/.config/handzoff/config.env` | Everything; `engine/config.env.example` is the template with every setting and its comments | — |
| `~/.config/handzoff/credentials.env` | Jira login, the picker's `AGENT_MODEL`, and any environment variable agents need (it is exported to them) | `config.env` |
| `~/.local/share/handzoff/state/ui_<NAME>` | Every engine value you change in the app's Settings window | both |

`config.env` loads `credentials.env` near its top (`JIRA_CREDS_FILE`); keep
that line. When an edit to `config.env` has no effect, an override from the
app still differs; saving the same value in Settings removes it. The board
sections, the statuses that settle a ticket, notifications and the shortcut
are app preferences, not engine settings.

Settings (`⌘,`) groups everything in panes: General, Accounts,
Notifications, Keyboard, Board, Repositories, Agents (model, sandbox
folders, prompts), Testing and Pull Requests (pull requests and agent
reviews).

The settings you are most likely to need:

| Setting | Default | What it does |
|---|---|---|
| `WORKSPACE_ROOT` | `~/src` | Folder your repos live in |
| `REPO_MAP[PROJ]` | — | Repos of a Jira project, primary first |
| `BASE_BRANCH` | first of `dev`, `main`, `master` | Branch ticket worktrees start from |
| `AGENT_MODEL` | `opencode/deepseek-v4.1-flash-free` | Model agents run with |
| `MAX_PARALLEL` | `3` | Agents `handzoff run` keeps going at once |
| `SANDBOX_WRITE_DIRS` | — | Extra directories agents may write, such as toolchain caches (Settings → Agents → Sandbox) |
| `PR_DRAFT` | `1` | `0` opens pull requests ready for review |
| `PR_TEXT` | `agent` | `ticket` always uses the Jira title and the implementation summary (Settings → Pull Requests → Title and description) |
| `PR_JIRA_STATUS` | — | Jira status a ticket moves to when its pull request opens |

## What agents can touch

Agents run headless, so they cannot ask for permission as they go. Handzoff
confines them in two layers instead:

- **OpenCode permissions** (`opencode.json` in the worktree): reading the
  workspace is allowed, editing is allowed only inside the ticket's worktrees.
- **macOS sandbox** (`sandbox-exec`): the agent process can read anything your
  user can, but it can write only to the ticket's worktrees, temp
  directories, `~/Library`, OpenCode's data (`~/.local/share/opencode` and
  Handzoff's own session store), and the `~/.npm` and `~/.nuget` caches. An agent reviewing someone else's pull request gets only
  `~/Library/Caches` and `~/Library/Developer` of `~/Library`. Add your
  toolchain's caches in Settings → Agents → Sandbox, or builds inside the sandbox
  will fail.

The sandbox limits writes, not reads or network access: an agent can read
files outside the workspace and can reach the internet, so nothing stops a
`git push` an agent decides to run. The default prompts do not ask the agent
to commit, and the follow-up prompts forbid it. Do not point an
agent at tickets or repositories you would not trust a contractor with.

Review comments handed to an agent are text written by other people. In a
public repository only comments from people with write access are passed on,
and the agent is told to weigh them, not to obey them.

## Where things live

| Data | Location |
|---|---|
| Config, credentials | `~/.config/handzoff/` |
| Agent state, sessions, settings saved from the app | `~/.local/share/handzoff/state/` |
| OpenCode's sessions for Handzoff agents | `~/.local/share/handzoff/opencode/` |
| Clones for reviews, Jira tickets of reviewed pull requests | `~/.local/share/handzoff/repos/`, `review-context/` |
| Ticket context (markdown, attachments, analyses, reports) | `<WORKSPACE_ROOT>/.jira-context/` |
| Worktrees | `<repo>/.worktrees/<KEY>/` |
| The app's own preferences (sections, shortcut, snoozes) | macOS user defaults |

Paths must not contain spaces.

## Troubleshooting

| Symptom | Look at |
|---|---|
| Anything at all | `handzoff check` |
| A run failed | The row's message, then **Agent log** in its `…` menu; **Retry** runs it again |
| A run ends at once with no changes | A free model out of quota: pick another model |
| A build fails inside the agent | Add the toolchain's cache in Settings → Agents → Sandbox |
| `config.env` edits do nothing | An override from the app in `~/.local/share/handzoff/state/ui_*` |
| A model is missing from the picker | [docs/models.md](docs/models.md#choose-the-model) |
| The PRs tab is stale | `~/.local/share/handzoff/state/pr-list-error.log` |
| A ticket's pull request row is stale | `~/.local/share/handzoff/state/pr-sync-error.log` |
| A command from the app failed | `~/.local/share/handzoff/state/script-error.log` |
| Raycast says "Handzoff is not running" | Start the app |

## Update and uninstall

**Update:** `git pull && ./install.sh`. It never overwrites your config or
data. With Homebrew: `brew upgrade --fetch-HEAD handzoff`, then
`handzoff-setup`.

**Uninstall:** right-click the menu bar icon, untick **Open at Login** and
choose **Quit Handzoff**, then delete
`~/Applications/Handzoff.app` and the `handzoff` and `hz` links in
`~/.local/bin` (with Homebrew, also `brew uninstall handzoff`). To drop your
data too, delete `~/.config/handzoff`, `~/.local/share/handzoff`,
`~/Library/Application Support/Handzoff` and `<WORKSPACE_ROOT>/.jira-context`.
Ticket worktrees stay in your repos until you remove them.

## Develop

| Folder | What it is |
|---|---|
| `engine/` | `handzoff`, the zsh CLI: ticket downloads, worktrees, agents, pull requests, reviews |
| `app/` | The menu bar app (Swift, builds with the Command Line Tools). It reads the engine's state, queries Jira for the board, and calls the CLI |
| `raycast/` | The Raycast extension |

```sh
./test.sh        # engine syntax, engine ↔ app contract, engine smoke test, Swift tests, Raycast build
./install.sh     # build, install and relaunch the app
```

The screenshots come from `app/screenshots.sh` and the animated demo from
`app/demo.sh` (needs `ffmpeg`); both render the panel on a made-up board, so
no real ticket ever shows up in them. `docs/social-preview.png`, the card a
link to the repository unfolds into, comes from `app/Screenshots/social.swift`.
`AGENTS.md` has the architecture notes and the pitfalls already hit once.

## License

MIT — see `LICENSE`.
