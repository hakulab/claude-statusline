# AGENTS.md: statusline

`statusline` is a modular, non-blocking Nushell status line renderer for coding agent CLIs (Claude Code, Antigravity CLI, and extensible to future harnesses) with stale-while-revalidate caching and pluggable local and remote cost providers.

## Read before you edit

| When the change touches | Read                                                                      |
| ----------------------- | ------------------------------------------------------------------------- |
| CI or a workflow        | [devkit's CI guide](https://github.com/hakulab/devkit/blob/v3/docs/ci.md) |
| A release               | [RELEASING.md](RELEASING.md)                                              |

## Code

Wrap code and comments at 100 columns, counting the indent.

Keep the entry point at `src/statusline.nu` so `dk.mkNuApplication` installs `bin/statusline`. Keep imports unidirectional (`src/statusline.nu` → domain modules → shared helpers), and keep `src/segments/*.nu` harness-agnostic by normalizing harness-specific payloads in `src/harnesses.nu`.

## Verification

In each new checkout or worktree, run `nix develop -c true` once to install the pre-commit hooks and link their config, and never bypass them with `--no-verify` or `PREK_ALLOW_NO_CONFIG`.

```bash
nix flake check --all-systems
nix develop -c run-hooks
```
