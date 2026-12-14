# Connect a model

Agents run through [OpenCode](https://opencode.ai), so a model reaches them
through an OpenCode provider. Connect one with `opencode auth login`, check
that its models show up in `opencode models`, then pick one in the panel
footer (see [Choose the model](#choose-the-model)).

| You have | Provider | Model IDs |
|---|---|---|
| A Claude plan (Pro, Max, Team) | Claude Agent — runs Claude Code under OpenCode | `claude-agent/sonnet`, `claude-agent/opus` |
| An Anthropic Console API key | Anthropic | `anthropic/<model>` |
| A ChatGPT plan (Plus, Pro) | OpenAI, signed in with ChatGPT | `openai/<model>`, for example `openai/gpt-6.1-sol` |
| An OpenAI Platform API key | OpenAI | `openai/<model>` |
| Azure OpenAI deployments | Azure | `azure/<deployment>` |
| GitHub Copilot, Amazon Bedrock, Google Vertex or OpenRouter | that provider | for example `github-copilot/claude-sonnet-5.5` |
| Nothing yet | OpenCode's free models (the default) | `opencode/deepseek-v4.1-flash-free` |

**Environment variables go in `~/.config/handzoff/credentials.env`.** The app
starts agents with a clean environment, so a variable exported in your shell
(`AZURE_RESOURCE_NAME`, `OPENCODE_CLAUDE_PATH`, …) never reaches them. Every
line of `credentials.env` is exported to the agent.

## Claude with a Claude plan (Claude Agent)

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
binary in `credentials.env`; if it is too old, run `claude update`.

## Claude with an API key

Create a key in the [Anthropic Console](https://console.anthropic.com), run
`opencode auth login`, pick **Anthropic** and paste the key. Check with
`opencode models | grep anthropic/`.

## OpenAI with a ChatGPT plan

Run `opencode auth login`, pick **OpenAI**, then **Sign in with ChatGPT**, and
finish the sign-in in the browser. Usage counts against your plan, so these
models show no cost. Check with `opencode models | grep openai/`.

OpenCode caps the context window of ChatGPT sign-ins below each model's real
limit. To lift the cap, add this to `~/.config/opencode/opencode.jsonc`:

```jsonc
"plugins": ["-opencode.provider.openai-context-caps"]
```

## OpenAI with an API key

Create a key on the [OpenAI Platform](https://platform.openai.com/api-keys),
run `opencode auth login`, pick **OpenAI** and paste the key. Check with
`opencode models | grep openai/`.

## Azure OpenAI

Run `az login` (Azure CLI), then `opencode auth login`, pick **Azure** and
choose **Microsoft Entra ID (Azure CLI)**, or paste an API key. Put the
resource name in `credentials.env` as `AZURE_RESOURCE_NAME=...`. Your
deployment names are the model IDs (`azure/<deployment>`, lowercase); your
account needs the **Cognitive Services OpenAI User** role.

## Choose the model

Pick the model in the panel footer. The picker saves your choice as
`AGENT_MODEL` in `~/.config/handzoff/credentials.env`, and new runs use it. You
can also set it there by hand:

```sh
AGENT_MODEL="claude-agent/sonnet"   # or "openai/gpt-6.1-sol"
```

Without a choice, agents run on `opencode/deepseek-v4.1-flash-free`. A free
model can fail quietly once its quota runs out: the run ends at once, with no
error and no changes. Pick another model and retry.

The picker lists what `opencode models` lists. Handzoff runs OpenCode with a
session database of its own, which registers only OpenCode's built-in
providers. A provider you added only in the OpenCode desktop app is missing
there; declare it as a `provider` block in `~/.config/opencode/opencode.jsonc`.

`handzoff check` warns when OpenCode does not offer the model agents run with.
