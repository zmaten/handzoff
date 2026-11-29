# Handzoff app

macOS menu bar app for Handzoff: shows assigned Jira tickets and the state of
their agents (run by the engine in `../engine`), and runs Analyze / Implement /
Test / Prompt from each row. Also publishes a ticket snapshot and accepts
`handzoff://` links for the Raycast extension in `../raycast`.

## Requirements

- macOS 13+, Command Line Tools (`swift build` — no full Xcode needed)
- Engine config, see `../engine/config.env.example`

## Build & run

```sh
./build-app.sh && open Handzoff.app
```

## Diagnostics

```sh
.build/release/handzoff-app --config-check   # verify config parsing
swift build --product test-core && .build/debug/test-core
```

## Notes

- Agent liveness/failures come from the engine's `state/agents.json`
  (`{KEY: {pid, exit, files}}`); PIDs are checked with `kill(pid, 0)`.
- Settled, snoozed and hidden marks are local only (UserDefaults) and never touch Jira.
