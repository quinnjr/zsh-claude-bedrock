# zsh-claude-bedrock

A small zsh plugin for switching [Claude Code](https://claude.com/claude-code) onto
Amazon Bedrock with named AWS profile/region pairs, and switching back cleanly.

```zsh
cbr add work my-sso-profile us-east-1
cbr add lab  lab-admin      us-west-2 us.anthropic.claude-opus-5-5
cbr on work     # CLAUDE_CODE_USE_BEDROCK=1, AWS_PROFILE=my-sso-profile, AWS_REGION=us-east-1
claude
cbr off         # Bedrock off; your previous AWS_PROFILE / AWS_REGION / ANTHROPIC_MODEL restored
```

## Commands

| Command | What it does |
| --- | --- |
| `cbr add <name> <aws-profile> <aws-region> [model]` | Store (or replace) a profile. The optional model sets `ANTHROPIC_MODEL`. |
| `cbr rm <name>` | Delete a stored profile. |
| `cbr ls` | List stored profiles (`*` marks the default). |
| `cbr default <name>` | Set the profile a bare `cbr on` uses. The first profile added becomes the default. |
| `cbr on [name]` | Export `CLAUDE_CODE_USE_BEDROCK=1`, `AWS_PROFILE`, `AWS_REGION` (and `ANTHROPIC_MODEL` if stored). |
| `cbr off` | Turn Bedrock off and restore the values you had before the first `cbr on`. |
| `cbr` / `cbr status` | Show what is currently set. |
| `cbr help` | Show usage. |

Notes:

- `cbr` changes the **current shell**, so run `claude` from the same shell after `cbr on`.
- Switching directly between profiles (`cbr on a`, then `cbr on b`) is fine; `cbr off` still
  restores what you had before `a`, including whether each variable was exported, set but
  empty, or unset.
- Tab completion covers subcommands, stored profile names, and AWS profile names (for `cbr add`).

## Install

### Install script

```zsh
curl -fsSL https://raw.githubusercontent.com/quinnjr/zsh-claude-bedrock/main/install.sh | sh
```

It detects oh-my-zsh: if present, it clones into `$ZSH_CUSTOM/plugins/claude-bedrock` and adds
`claude-bedrock` to `plugins=(...)` in `~/.zshrc`; otherwise it clones into
`~/.zsh/zsh-claude-bedrock` and appends a `source` line. A custom `--dir` always uses a `source`
line, since oh-my-zsh only loads plugins from its own folders. It finds your `.zshrc` via `ZDOTDIR`
and picks up a `ZSH_CUSTOM=` set in it. Run it again to update; a timestamped backup of your
`.zshrc` is written before any edit.

```zsh
sh install.sh --help                      # options
sh install.sh --ref v1.0.0                # pin a tag or branch (re-run without --ref to unpin)
sh install.sh --dir ~/somewhere --no-rc   # custom location, leave ~/.zshrc alone
curl -fsSL https://raw.githubusercontent.com/quinnjr/zsh-claude-bedrock/main/install.sh | sh -s -- --uninstall
```

Uninstalling removes the checkout and the `.zshrc` entry; stored profiles are kept. The installer
only ever updates or deletes a directory that is a checkout of this repo.

### oh-my-zsh

```zsh
git clone https://github.com/quinnjr/zsh-claude-bedrock \
  ${ZSH_CUSTOM:-~/.oh-my-zsh/custom}/plugins/claude-bedrock
```

Then add `claude-bedrock` to `plugins=(...)` in `~/.zshrc`.

### antidote

```zsh
quinnjr/zsh-claude-bedrock
```

### zinit

```zsh
zinit light quinnjr/zsh-claude-bedrock
```

### Manual

```zsh
git clone https://github.com/quinnjr/zsh-claude-bedrock ~/.zsh/zsh-claude-bedrock
f=~/.zsh/zsh-claude-bedrock/claude-bedrock.plugin.zsh
printf '\nif [ -f "%s" ]; then source "%s"; fi # zsh-claude-bedrock\n' "$f" "$f" >> ~/.zshrc
```

This writes the same line `install.sh` uses, so the installer can later update or uninstall it.
For tab completion, source it after `compinit` (oh-my-zsh does this for you).

## Storage

Profiles are stored in `${CLAUDE_BEDROCK_HOME:-${XDG_CONFIG_HOME:-~/.config}/claude-bedrock}`:

- `profiles`: one profile per line, `name<TAB>aws-profile<TAB>region<TAB>model`. It's safe to
  edit by hand; CRLF line endings and a missing final newline are tolerated, and a symlinked
  file (e.g. from a dotfiles manager) stays a symlink.
- `default`: the name of the default profile.

## Requirements

- zsh 5.1 or newer
- AWS credentials for the profiles you store (`aws configure` / `aws configure sso`). The AWS
  CLI is optional; if present, `cbr add` warns about unknown profile names.

## License

MIT
