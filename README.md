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

It has three parts:

| Part | What it is |
|---|---|
| `engine/` | `handzoff`, a zsh CLI that does all the work: Jira, worktrees, agents |
| `app/` | The menu bar app. It reads the engine's state and calls the CLI |
| `raycast/` | A Raycast extension: search tickets and run the same actions |

## Requirements

- macOS 13 or later, with the Xcode Command Line Tools (`xcode-select --install`)
- [OpenCode](https://opencode.ai) connected to at least one model provider —
  see [Use Claude](#use-claude)
- [jarkdown](https://pypi.org/project/jarkdown/) (`pipx install jarkdown`) — exports a ticket to markdown
- `jq` (`brew install jq`); `git`, `curl` and `sqlite3` ship with macOS

`./install.sh` offers to install OpenCode, jq and jarkdown when they are
missing, so you can skip those three.
- Optional: `pandoc`, to copy an analysis brief into Jira with its formatting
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
  (`opencode auth login`, see [Use Claude](#use-claude));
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

Run `./install.sh` again to update after a `git pull`. It never overwrites
your config or data. `HANDZOFF_NO_APP=1 ./install.sh` installs only the CLI.

## Use Claude

Agents run through OpenCode, so Claude reaches them through an OpenCode
provider. Pick one of these:

| You have | Provider | Model IDs |
|---|---|---|
| A Claude plan (Pro, Max, Team) | Claude Agent — runs Claude Code under OpenCode | `claude-agent/sonnet`, `claude-agent/opus` |
| An Anthropic Console API key | Anthropic | `anthropic/<model>` |
| GitHub Copilot, Amazon Bedrock, Google Vertex or OpenRouter | that provider | for example `github-copilot/claude-sonnet-5.5` |

### With a Claude plan (Claude Agent)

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

### With an API key

Create a key in the [Anthropic Console](https://console.anthropic.com), run
`opencode auth login`, pick **Anthropic** and paste the key. Check with
`opencode models | grep anthropic/`.

### Choose the model

Pick the model in the panel footer's model picker. It saves your choice as
`AGENT_MODEL` in `~/.config/handzoff/credentials.env`, and new runs use it.
You can also set it there by hand:

```sh
AGENT_MODEL="claude-agent/sonnet"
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
commit and open the pull request yourself. A bare `git push` in a ticket
worktree only ever publishes the ticket's own branch.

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
handzoff run            # fetch assigned tickets and start agents for the new ones
DRY_RUN=1 handzoff run  # show what would happen
```

The board's sections are JQL queries you edit in the app's Settings, along
with the prompts, the repo map and the editor used to open worktrees.

## What agents can touch

Agents run headless, so they cannot ask for permission as they go. Handzoff
confines them in two layers instead:

- **OpenCode permissions** (`opencode.json` in the worktree): reading the
  workspace is allowed, editing is allowed only inside the ticket's worktrees.
- **macOS sandbox** (`sandbox-exec`): the agent process can read anything your
  user can, but can write only to the ticket's worktrees, temp directories,
  `~/Library`, and the `~/.npm` and `~/.nuget` caches. Add your toolchain's
  caches with `SANDBOX_WRITE_DIRS` in `config.env`.

The sandbox limits writes, not reads or network access: an agent can read
files outside the workspace and can reach the internet. Do not point it at
tickets or repositories you would not trust a contractor with.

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

`AGENTS.md` has the architecture notes and the pitfalls already hit once.

## License

MIT — see `LICENSE`.
