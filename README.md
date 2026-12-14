<p align="center">
  <img src="app/Icon/logo.png" alt="Handzoff logo: two raised hands" width="256" height="256">
</p>

# Handzoff

Hand your Jira tickets to coding agents, and keep an eye on them from the
macOS menu bar.

Handzoff downloads each assigned ticket (description and attachments), gives
it its own git worktree and branch, and runs an [OpenCode](https://opencode.ai)
agent on it in three phases you start with one click: **Analyze**,
**Implement**, **Test**. The menu bar panel shows which tickets are running,
which failed, and which are waiting for you — to review a change or to answer
a question the agent stopped on.

What makes it safe to leave running:

- **Agents cannot write outside their ticket.** Each one runs in the macOS
  sandbox: it can read your code, but its writes are confined to the ticket's
  worktrees and a short list of cache and temp directories
  ([details](#what-agents-can-touch)).
- **Agents never push.** Nothing is committed or pushed until you click
  "Open draft pull request", and the pull request opens as a draft.
- **An agent asks instead of guessing.** When it reaches a decision that is
  yours, it stops and the question lands in your Inbox.
- **Any model.** Agents run on OpenCode, so Claude, OpenAI or any other
  provider you connect.
- **All of it is local.** A zsh script and a native menu bar app: no server,
  no account, no telemetry. Your Jira token stays in a file only you can read.

Want a look before setting anything up? Once it is [installed](#install),
`handzoff demo` opens the app on a made-up board and walks one ticket from new
to merged, with no Jira, no OpenCode and no config.

<p align="center">
  <img src="docs/screenshots/demo.gif" alt="One ticket from new to merged: analyzed, implemented, a question answered, tested, published as a draft pull request, approved and merged, while two other tickets run beside it" width="600">
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/inbox.png" alt="The Inbox tab: only the tickets waiting on you"></td>
    <td width="50%"><img src="docs/screenshots/board.png" alt="The Board tab: tickets grouped into Needs you, Verified, Running and Not started"></td>
  </tr>
  <tr>
    <td align="center"><b>Inbox</b> — only what needs you: a question, a change to review, a paused run</td>
    <td align="center"><b>Board</b> — every ticket in the sprint, grouped by what its agent is doing</td>
  </tr>
</table>

The menu bar icon shows how things stand without opening the panel:

<p align="center">
  <img src="docs/screenshots/menubar.png" alt="The menu bar hands in four states: white or black when quiet, blue while agents run, glowing purple when something needs you, red when a run failed">
</p>

To open the panel from anywhere, press Control + Option + H:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/keys/control-option-h-dark.svg">
    <img src="docs/keys/control-option-h-light.svg" alt="Control + Option + H" width="300">
  </picture>
</p>

It has three parts:

| Part | What it is |
|---|---|
| `engine/` | `handzoff`, a zsh CLI that does all the work: Jira, worktrees, agents |
| `app/` | The menu bar app. It reads the engine's state and calls the CLI |
| `raycast/` | A Raycast extension: search tickets and run the same actions |

## Requirements

- macOS 13 or later, with the Xcode Command Line Tools (`xcode-select --install`)
- [OpenCode](https://opencode.ai) connected to at least one model provider —
  see [Connect a model](#connect-a-model-claude-or-openai)
- [jarkdown](https://pypi.org/project/jarkdown/) (`pipx install jarkdown`) — exports a ticket to markdown
- `jq` (`brew install jq`); `git`, `curl` and `sqlite3` ship with macOS

`./install.sh` offers to install OpenCode, jq and jarkdown when they are
missing, so you can skip those three.
- Optional: `pandoc`, to copy an analysis brief into Jira with its formatting
- Optional: the [GitHub CLI](https://cli.github.com) (`brew install gh`, then `gh auth login`), for pull requests
- A Jira Cloud site and an [API token](https://id.atlassian.com/manage-profile/security/api-tokens)

## Install

```sh
git clone https://github.com/zmaten/handzoff.git && cd handzoff
./install.sh
```

The installer:

- asks to install anything missing: OpenCode (its official installer, into
  `~/.opencode/bin`), jq (Homebrew) and jarkdown (pipx);
- on a first install, asks to connect OpenCode to a model provider
  (`opencode auth login`, see [Connect a model](#connect-a-model-claude-or-openai));
- links `handzoff` (and the short alias `hz`) into `~/.local/bin`;
- builds `Handzoff.app` into `~/Applications`, adds it to your login items and
  starts it.

`HANDZOFF_INSTALL_DEPS=yes` answers every install question with yes, `=no`
skips them. On a first install it also creates two files for you to fill in:

1. `~/.config/handzoff/credentials.env` — your Jira domain, email and API token.
2. `~/.config/handzoff/config.env` — set `WORKSPACE_ROOT` (the folder your
   repos live in) and `REPO_MAP` (which repos belong to which Jira project):

   ```sh
   WORKSPACE_ROOT="$HOME/src"
   REPO_MAP[PROJ]="backend,frontend"   # tickets PROJ-123 → ~/src/backend (primary), ~/src/frontend
   ```

Then check the setup:

```sh
handzoff check
```

It also warns when OpenCode does not offer the model agents run with
(`AGENT_MODEL`), for example when you skipped `opencode auth login` during
the install and the model's provider is not connected.

Run `./install.sh` again to update after a `git pull`. It never overwrites
your config or data. `HANDZOFF_NO_APP=1 ./install.sh` installs only the CLI.

With [Homebrew](https://brew.sh), the same without a checkout:

```sh
brew tap zmaten/handzoff https://github.com/zmaten/handzoff
brew install --HEAD handzoff
handzoff demo     # a look at the app on a made-up board; needs no setup
handzoff-setup    # the installer above, with the app already built
```

Run `handzoff-setup` again after a `brew upgrade`.

### Try it first

```sh
handzoff demo
```

A second pair of hands appears in the menu bar, over a board of made-up
tickets. **Next** in its banner walks one ticket through every step: analyzed,
implemented, a question answered, tested, published as a draft pull request,
merged. The panel is the real one, so the tabs, the search, the question and
the review sheets all work; only the agents are missing. The demo reads and
writes nothing of yours: it runs on a scratch directory and its buttons start
nothing. The x in the banner quits it.

## Connect a model (Claude or OpenAI)

Agents run through OpenCode, so a model reaches them through an OpenCode
provider. Pick one of these:

| You have | Provider | Model IDs |
|---|---|---|
| A Claude plan (Pro, Max, Team) | Claude Agent — runs Claude Code under OpenCode | `claude-agent/sonnet`, `claude-agent/opus` |
| An Anthropic Console API key | Anthropic | `anthropic/<model>` |
| A ChatGPT plan (Plus, Pro) | OpenAI, signed in with ChatGPT | `openai/<model>`, for example `openai/gpt-6.1-sol` |
| An OpenAI Platform API key | OpenAI | `openai/<model>` |
| Azure OpenAI deployments | Azure | `azure/<deployment>` |
| GitHub Copilot, Amazon Bedrock, Google Vertex or OpenRouter | that provider | for example `github-copilot/claude-sonnet-5.5` |

### Claude with a Claude plan (Claude Agent)

1. Install Claude Code 2.1.248 or later and sign in:

   ```sh
   curl -fsSL https://claude.ai/install.sh | bash
   claude auth login
   ```

2. Connect it to OpenCode:

   ```sh
   opencode auth login "Claude Agent"
   ```

   (Or run `opencode auth login` and pick **Claude Agent** from the list.)

3. Check that the models show up:

   ```sh
   opencode models | grep claude-agent
   ```

Effort levels are model variants: `claude-agent/opus#high`. If OpenCode says
Claude Code is not installed, set `OPENCODE_CLAUDE_PATH` to the `claude`
binary; if it is too old, run `claude update`.

### Claude with an API key

Create a key in the [Anthropic Console](https://console.anthropic.com), run
`opencode auth login`, pick **Anthropic** and paste the key. Check with
`opencode models | grep anthropic/`.

### OpenAI with a ChatGPT plan

Run `opencode auth login`, pick **OpenAI**, then **Sign in with ChatGPT**, and
finish the sign-in in the browser. Usage counts against your plan, so these
models show no cost. Check with `opencode models | grep openai/`.

OpenCode caps the context window of ChatGPT sign-ins below each model's real
limit. To lift the cap, add this to `~/.config/opencode/opencode.jsonc`:

```jsonc
"plugins": ["-opencode.provider.openai-context-caps"]
```

### OpenAI with an API key

Create a key on the [OpenAI Platform](https://platform.openai.com/api-keys),
run `opencode auth login`, pick **OpenAI** and paste the key. Check with
`opencode models | grep openai/`.

### Azure OpenAI

Run `az login` (Azure CLI), then `opencode auth login`, pick **Azure** and
choose **Microsoft Entra ID (Azure CLI)**, or paste an API key. Set the
resource name with `AZURE_RESOURCE_NAME`. Your deployment names are the model
IDs (`azure/<deployment>`, lowercase); your account needs the **Cognitive
Services OpenAI User** role.

### Choose the model

Pick the model in the panel footer's model picker. It saves your choice as
`AGENT_MODEL` in `~/.config/handzoff/credentials.env`, and new runs use it.
You can also set it there by hand:

```sh
AGENT_MODEL="claude-agent/sonnet"   # or "openai/gpt-6.1-sol"
```

The picker lists what `opencode models` lists. A provider you added only in
the OpenCode desktop app may be missing there; declare it in
`~/.config/opencode/opencode.jsonc` instead.

## Use

Click the hands in the menu bar. Each row is a ticket; hover it for the actions.

| Action | What the agent does | What it leaves |
|---|---|---|
| Analyze | Reads the ticket and the code. Changes nothing | `KEY-analysis.md`, the list of repos to change |
| Implement | Makes the change in the ticket's worktrees | Uncommitted changes, `KEY-summary.md` |
| Test | Runs the tests and checks the result | `KEY-test-report.md` with a PASS / FAIL / INCONCLUSIVE verdict |
| Prompt | Follows a free-form instruction of yours | Whatever you asked for |

With the default prompts an agent leaves its changes uncommitted. Review the
worktree (`<repo>/.worktrees/<KEY>`, branch `feat/<KEY>` or `fix/<KEY>`), then
publish it from the review sheet, or commit and push yourself. A bare
`git push` in a ticket worktree only ever publishes the ticket's own branch.

### Keyboard

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/keys/control-option-h-dark.svg">
    <img src="docs/keys/control-option-h-light.svg" alt="Control + Option + H" width="300">
  </picture>
</p>

`⌃⌥H` (Control + Option + H) shows the panel from anywhere with the first row selected. Press it
again to hide the panel; the app you were in gets the keyboard back.
Settings → Keyboard changes the modifiers or turns the shortcut off.

The shortcut opens the panel in the middle of the screen with the pointer; a
click on the menu bar icon opens it under the icon. Settings → Appearance →
Panel position can pin it to either place instead.

| Key | In the panel |
|---|---|
| `↑` `↓` | Move through the search field, the tabs, then the rows, section headers and fold toggles |
| `←` `→` | On the tabs: switch tab. On a row: walk its actions; left of the row is the state icon's action (pause, resume, retry) |
| `↩` or space | Run what is selected: the row's click, an action, a fold. On `…` it opens the row's whole menu, where arrows and `↩` work as in any menu |
| `/` or `⌘F` | Go to search |
| `⌘1`–`⌘4` | Jump to Inbox, Board, PRs, Archive |
| `⌘K` `⌘R` `⌘,` | Command palette, refresh, Settings |
| `esc` | Clear the search, then close the panel |

### Pull requests

Click a row that is ready for review: the sheet shows the agent's summary, the
changed files and a title you can edit. **Open draft pull request** commits the
changes, pushes the ticket branch and opens one pull request per changed
repository. Its description is one the agent wrote for reviewers while
implementing, or the summary when there is none (`PR_BODY=summary` in
`config.env` always uses the summary). This needs the GitHub CLI.

| Row says | Meaning | What you can do |
|---|---|---|
| In review | Checks are running or reviewers have not answered | Nothing; it is not in the Inbox |
| Pull request blocked | Checks fail, or the branch conflicts | **Fix failing checks** hands the failing logs to the agent |
| Pull request needs you | Changes requested, open comments, or approved and ready to merge | **Address review comments** hands the open threads to the agent |
| In review, "waiting for another look" | You pushed or replied after the feedback; the reviewer has not come back | Nothing |
| Changes ready | The agent changed the worktree after the pull request opened | Review, then **Push changes to the pull request** |

Agents never commit to a pull request or push by themselves: what they change
stays in the worktree until you push it from the sheet. A pull request you
opened by hand for a ticket branch is picked up too. When every pull request of
a ticket has merged, the ticket settles, and worktrees that hold nothing else
are removed (branches stay). A ticket you already settled comes back to the
board while its pull request needs you, and returns to the archive afterwards.

Opening a pull request adds it to the Jira ticket as a web link, and moves the
ticket to `PR_JIRA_STATUS` when you set one. The title template, draft mode and
the Jira steps are settings in `config.env`; see `engine/config.env.example`.

The **PRs** tab is the wider view: every open pull request you wrote and every
one waiting for your review, across all repositories your GitHub login can
see, not only the ones mapped to a Jira project. Each list leads with what
needs you. A review counts as waiting for you when it was requested, requested
again, or when the author pushed after your last review. Click a row to open
the pull request in the browser, or its ticket chip to find the ticket in the
panel. A row shows the pull request's labels, each with a dot in its colour;
what does not fit is cut, and the tooltip lists them all. The search finds
labels too. Narrow the lists with `PR_LIST_FILTER`, for example `org:acme`.

Two things raise a notification, also when they happened while the app was not
running: a pull request that newly asks for your review (requested, requested
again, or pushed to after your review), and new feedback on a pull request of
yours (a review of any kind, or a reviewer's comment on an open thread). Click
the notification to open the pull request.

A pull request waiting for your review can go to an agent first: hover its row
and click the sparkles button, or run `handzoff review OWNER/REPO#NUMBER`. The
agent reads the pull request at its head commit, with the Jira ticket it names
when there is one, and writes down what it finds. The row then shows a chip
with the number of findings; click it for the verdict, the summary and each
finding with its file and line.

Untick what you do not agree with, then **Post as draft review**. The ticked
findings become a pending review on GitHub: comments on their lines, and
findings without a line in the diff as notes in the review's text. Only you
see a pending review. **Finish on GitHub** opens the pull request, where you
edit it, choose approve or request changes, and submit. Nothing reaches the
author before that. **Copy as Markdown** gives you the same findings as text
instead. `DRY_RUN=1 handzoff review-post KEY` prints the review it would post.

When you have read enough yourself, hover the row and click the green
checkmark, or choose **Approve…** from its menu. After you confirm, the
approval is submitted on GitHub at once, for the commit the row shows. It is
refused when the author pushed since or when you have a draft review there. A
row you approved offers it again after the author pushes. On the command line:
`handzoff approve OWNER/REPO#NUMBER HEAD`.

| Row shows | Meaning |
|---|---|
| "Agent is reviewing" | The agent is reading; the pull request was fetched first |
| A chip, "3 findings" | The review is done; red for a blocker, orange for a major finding |
| A dimmed chip with a clock | The author pushed since; hover the row to review again |
| "Agent review failed" | Hover the row for the reason, click the button to try again |
| "Your review is not submitted" | The draft is on GitHub and waits for you to submit it |

The agent works in a checkout of its own, next to the ticket worktrees of your
clone of the repository. For a repository you have not cloned, Handzoff keeps
a clone under `~/.local/share/handzoff/repos`. The review is removed once the
pull request is merged or closed; **Discard** in the findings removes it
sooner. Pull requests by authors outside the repository's team are not handed
to an agent, because an agent reads and may run what a pull request contains;
`REVIEW_ANY_AUTHOR=1` in `config.env` lifts that.

For tests against running services, set `TEST_STACK_UP` and `TEST_STACK_DOWN`
in `config.env`. Handzoff starts the stack before each test run, on a port of
its own per ticket, tells the agent where it is, and takes it down afterwards.
The stack commands run outside the sandbox, so the agent never needs Docker or
credentials itself. See the comments in `engine/config.env.example`.

When an agent cannot decide something on its own it stops and asks; the row
moves to the Inbox, and your answer resumes the same session.

Everything the app does is also a CLI command — `handzoff help` lists them:

```sh
handzoff analyze PROJ-123
handzoff implement PROJ-123
handzoff pr PROJ-123    # commit, push, open a draft pull request
handzoff run            # fetch assigned tickets and start agents for the new ones
DRY_RUN=1 handzoff run  # show what would happen
```

The app's Settings (`⌘,`) edit what `config.env` holds without rewriting
it: the Jira account, the board's JQL sections, the repo map and base
branch, the model, sandbox folders and prompts, the test stack, pull request
and agent review options, and which notifications you get.

## What agents can touch

Agents run headless, so they cannot ask for permission as they go. Handzoff
confines them in two layers instead:

- **OpenCode permissions** (`opencode.json` in the worktree): reading the
  workspace is allowed, editing is allowed only inside the ticket's worktrees.
- **macOS sandbox** (`sandbox-exec`): the agent process can read anything your
  user can, but can write only to the ticket's worktrees, temp directories,
  `~/Library`, and the `~/.npm` and `~/.nuget` caches. An agent reviewing
  someone else's pull request gets only `~/Library/Caches` and
  `~/Library/Developer` of `~/Library`. Add your toolchain's caches in
  Settings → Agents → Sandbox (`SANDBOX_WRITE_DIRS`).

The sandbox limits writes, not reads or network access: an agent can read
files outside the workspace and can reach the internet. Do not point it at
tickets or repositories you would not trust a contractor with.

Review comments handed to an agent are text written by other people. In a
public repository only comments from people with write access are passed on,
and the agent is told to weigh them, not to obey them.

## Where things live

| Data | Location |
|---|---|
| Config, credentials | `~/.config/handzoff/` |
| Agent state, sessions, settings saved from the app | `~/.local/share/handzoff/` |
| Ticket context (markdown, attachments, analyses, reports) | `<WORKSPACE_ROOT>/.jira-context/` |
| Worktrees | `<repo>/.worktrees/<KEY>/` — add `.worktrees/` to the repo's `.gitignore` |

Paths must not contain spaces.

## Develop

```sh
./test.sh        # engine syntax, engine ↔ app contract, engine smoke test, Swift tests, Raycast build
./install.sh     # build, install and relaunch the app
```

The screenshots above come from `app/screenshots.sh`: it renders the panel on a
made-up board (`HANDZOFF_DEMO=1`), so no real ticket ever shows up in them.
The animated demo comes from `app/demo.sh` (needs `ffmpeg`), which walks one
made-up ticket through every step the same way; `handzoff demo` shows the same
steps in the app. `docs/social-preview.png`, the card a link to the repository
unfolds into, comes from `app/Screenshots/social.swift`.

`AGENTS.md` has the architecture notes and the pitfalls already hit once.

## License

MIT — see `LICENSE`.
