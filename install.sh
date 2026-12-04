#!/bin/sh
# Install (or update / uninstall) zsh-claude-bedrock.
#
#   curl -fsSL https://raw.githubusercontent.com/quinnjr/zsh-claude-bedrock/main/install.sh | sh
#   sh install.sh [--dir <path>] [--ref <branch|tag>] [--no-rc] [--uninstall]
#
# With oh-my-zsh it clones into $ZSH_CUSTOM/plugins/claude-bedrock and adds
# `claude-bedrock` to plugins=(...) in ~/.zshrc. Without oh-my-zsh it clones into
# ~/.zsh/zsh-claude-bedrock and appends a `source` line to ~/.zshrc.
# Running it again updates the existing checkout. Your stored profiles are never touched.
set -eu

REPO_URL=${CBR_REPO_URL:-https://github.com/quinnjr/zsh-claude-bedrock.git}
PLUGIN=claude-bedrock
REF=""
DIR=""
EDIT_RC=1
UNINSTALL=0
ZSHRC="${ZDOTDIR:-$HOME}/.zshrc"
OMZ_DIR="${ZSH:-$HOME/.oh-my-zsh}"
MARKER="# zsh-claude-bedrock"

say()  { printf '%s\n' "cbr-install: $*"; }
die()  { printf '%s\n' "cbr-install: error: $*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
Usage: install.sh [--dir <path>] [--ref <branch|tag>] [--no-rc] [--uninstall]

  --dir <path>   install location (default: $ZSH_CUSTOM/plugins/claude-bedrock with
                 oh-my-zsh, otherwise ~/.zsh/zsh-claude-bedrock)
  --ref <ref>    branch or tag to install (default: the repo's default branch)
  --no-rc        don't edit ~/.zshrc
  --uninstall    remove the plugin and its ~/.zshrc entry (stored profiles are kept)
USAGE
}

need_arg() {
  if [ "$1" -lt 2 ]; then
    die "$2 needs a value"
  fi
}

while [ $# -gt 0 ]; do
  case $1 in
    --dir)       need_arg $# "$1"; DIR=$2; shift 2 ;;
    --ref)       need_arg $# "$1"; REF=$2; shift 2 ;;
    --no-rc)     EDIT_RC=0; shift ;;
    --uninstall) UNINSTALL=1; shift ;;
    -h|--help)   usage; exit 0 ;;
    *)           die "unknown option: $1 (try --help)" ;;
  esac
done

if [ -f "$OMZ_DIR/oh-my-zsh.sh" ]; then
  MODE=omz
  if [ -z "$DIR" ]; then
    DIR="${ZSH_CUSTOM:-$OMZ_DIR/custom}/plugins/$PLUGIN"
  fi
else
  MODE=plain
  if [ -z "$DIR" ]; then
    DIR="$HOME/.zsh/zsh-claude-bedrock"
  fi
fi

backup_rc() {
  cp -p "$ZSHRC" "$ZSHRC.bak-cbr.$(date +%Y%m%d%H%M%S)"
}

# Adds `claude-bedrock` to the first plugins=(...) list in .zshrc (single- or multi-line).
omz_enable() {
  if [ ! -f "$ZSHRC" ]; then
    say "no $ZSHRC found; add '$PLUGIN' to plugins=(...) yourself"
    return 0
  fi
  if awk -v p="$PLUGIN" '
      /^[[:space:]]*plugins=\(/ { inlist = 1 }
      inlist { n = split($0, w, /[[:space:]()=]+/); for (i = 1; i <= n; i++) { if (w[i] == p) { found = 1 } } }
      inlist && /\)/ { exit }
      END { exit found ? 0 : 1 }' "$ZSHRC"; then
    say "'$PLUGIN' already in plugins=(...)"
    return 0
  fi
  if ! grep -q '^[[:space:]]*plugins=(' "$ZSHRC"; then
    say "no plugins=(...) line in $ZSHRC; add '$PLUGIN' to it yourself"
    return 0
  fi
  backup_rc
  tmp=$(mktemp "${ZSHRC}.XXXXXX")
  awk -v p="$PLUGIN" '
    !done && /^[[:space:]]*plugins=\(/ {
      if ($0 ~ /\)/) { sub(/\)/, " " p ")") } else { print; print "  " p; done = 1; next }
      done = 1
    }
    { print }' "$ZSHRC" > "$tmp"
  cat "$tmp" > "$ZSHRC"   # keep the original file (and any symlink) in place
  rm -f "$tmp"
  say "added '$PLUGIN' to plugins=(...) in $ZSHRC"
}

omz_disable() {
  if [ ! -f "$ZSHRC" ]; then
    return 0
  fi
  if ! grep -qw "$PLUGIN" "$ZSHRC"; then
    return 0
  fi
  backup_rc
  tmp=$(mktemp "${ZSHRC}.XXXXXX")
  awk -v p="$PLUGIN" '
    /^[[:space:]]*plugins=\(/ { inlist = 1 }
    inlist {
      line = $0
      if (line ~ "^[[:space:]]*" p "[[:space:]]*$") { next }
      while (match(line, "[( ]" p "[ )]")) {
        line = substr(line, 1, RSTART) substr(line, RSTART + RLENGTH - 1)
      }
      gsub(/\( +/, "(", line)
      gsub(/ +\)/, ")", line)
      $0 = line
      if ($0 ~ /\)/) { inlist = 0 }
    }
    { print }' "$ZSHRC" > "$tmp"
  cat "$tmp" > "$ZSHRC"
  rm -f "$tmp"
  say "removed '$PLUGIN' from plugins=(...) in $ZSHRC"
}

plain_enable() {
  line="[ -f \"$DIR/$PLUGIN.plugin.zsh\" ] && source \"$DIR/$PLUGIN.plugin.zsh\" $MARKER"
  if [ -f "$ZSHRC" ] && grep -qF "$MARKER" "$ZSHRC"; then
    say "source line already in $ZSHRC"
    return 0
  fi
  if [ -f "$ZSHRC" ]; then
    backup_rc
  fi
  printf '\n%s\n' "$line" >> "$ZSHRC"
  say "added source line to $ZSHRC"
}

plain_disable() {
  if [ ! -f "$ZSHRC" ]; then
    return 0
  fi
  if ! grep -qF "$MARKER" "$ZSHRC"; then
    return 0
  fi
  backup_rc
  tmp=$(mktemp "${ZSHRC}.XXXXXX")
  grep -vF "$MARKER" "$ZSHRC" > "$tmp" || true
  cat "$tmp" > "$ZSHRC"
  rm -f "$tmp"
  say "removed source line from $ZSHRC"
}

if [ "$UNINSTALL" -eq 1 ]; then
  if [ "$EDIT_RC" -eq 1 ]; then
    if [ "$MODE" = omz ]; then
      omz_disable
    else
      plain_disable
    fi
  fi
  if [ -d "$DIR/.git" ]; then
    rm -rf "$DIR"
    say "removed $DIR"
  elif [ -e "$DIR" ]; then
    die "$DIR exists but is not a git checkout; not removing it"
  fi
  say "done. Stored profiles in ${CLAUDE_BEDROCK_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/claude-bedrock} were left in place."
  exit 0
fi

if ! command -v git >/dev/null 2>&1; then
  die "git is required"
fi
if ! command -v zsh >/dev/null 2>&1; then
  say "warning: zsh not found on PATH"
fi

if [ -d "$DIR/.git" ]; then
  say "updating $DIR"
  git -C "$DIR" fetch --quiet --tags origin
  if [ -n "$REF" ]; then
    git -C "$DIR" checkout --quiet "$REF"
  fi
  if git -C "$DIR" symbolic-ref -q HEAD >/dev/null; then
    git -C "$DIR" pull --quiet --ff-only
  fi
elif [ -e "$DIR" ]; then
  die "$DIR exists and is not a git checkout; remove it or pass --dir"
else
  say "cloning into $DIR"
  mkdir -p "$(dirname "$DIR")"
  if [ -n "$REF" ]; then
    git clone --quiet --branch "$REF" "$REPO_URL" "$DIR"
  else
    git clone --quiet "$REPO_URL" "$DIR"
  fi
fi

if [ "$EDIT_RC" -eq 1 ]; then
  if [ "$MODE" = omz ]; then
    omz_enable
  else
    plain_enable
  fi
fi

say "installed. Open a new shell (or run: exec zsh), then try: cbr help"
