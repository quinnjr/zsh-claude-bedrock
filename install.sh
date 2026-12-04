#!/bin/sh
# Install (or update / uninstall) zsh-claude-bedrock.
#
#   curl -fsSL https://raw.githubusercontent.com/quinnjr/zsh-claude-bedrock/main/install.sh | sh
#   sh install.sh [--dir <path>] [--ref <branch|tag>] [--no-rc] [--uninstall]
#
# With oh-my-zsh it clones into $ZSH_CUSTOM/plugins/claude-bedrock and adds
# `claude-bedrock` to plugins=(...) in your .zshrc. Otherwise (or with a custom --dir)
# it clones into ~/.zsh/zsh-claude-bedrock and appends a `source` line to your .zshrc.
# Running it again updates the existing checkout. Your stored profiles are never touched.
set -eu

REPO_URL=${CBR_REPO_URL:-https://github.com/quinnjr/zsh-claude-bedrock.git}
REPO_NAME=zsh-claude-bedrock
PLUGIN=claude-bedrock
REF=""
DIR=""
EDIT_RC=1
UNINSTALL=0
OMZ_DIR="${ZSH:-$HOME/.oh-my-zsh}"
MARKER="# zsh-claude-bedrock"

say() { printf '%s\n' "cbr-install: $*"; }
die() { printf '%s\n' "cbr-install: error: $*" >&2; exit 1; }

usage() {
  cat <<'USAGE'
Usage: install.sh [--dir <path>] [--ref <branch|tag>] [--no-rc] [--uninstall]

  --dir <path>   install location (default: $ZSH_CUSTOM/plugins/claude-bedrock with
                 oh-my-zsh, otherwise ~/.zsh/zsh-claude-bedrock). A non-default location
                 is always loaded with a `source` line, even with oh-my-zsh.
  --ref <ref>    branch or tag to install (default: the repo's default branch; re-running
                 without --ref moves a pinned checkout back to it)
  --no-rc        don't edit your .zshrc
  --uninstall    remove the plugin and its .zshrc entry (stored profiles are kept)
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

# Make a user-supplied --dir absolute so the .zshrc entry works from any directory.
if [ -n "$DIR" ]; then
  case $DIR in
    /*) ;;
    *)  DIR="$(pwd)/$DIR" ;;
  esac
fi

# ZDOTDIR is often set in ~/.zshenv without export, so ask zsh for it.
ZDOT=""
if command -v zsh >/dev/null 2>&1; then
  if ! ZDOT=$(zsh -c 'print -r -- "${ZDOTDIR:-$HOME}"' 2>/dev/null); then
    ZDOT=""
  fi
fi
if [ -z "$ZDOT" ]; then
  ZDOT="${ZDOTDIR:-$HOME}"
fi
ZSHRC="$ZDOT/.zshrc"

# ZSH_CUSTOM is usually set (unexported) in .zshrc; pick it up from there if needed.
omz_custom_dir() {
  if [ -n "${ZSH_CUSTOM:-}" ]; then
    printf '%s\n' "$ZSH_CUSTOM"
    return 0
  fi
  assign=""
  if [ -f "$ZSHRC" ]; then
    assign=$(grep -E '^[[:space:]]*(export[[:space:]]+)?ZSH_CUSTOM=' "$ZSHRC" | tail -n 1)
  fi
  if [ -n "$assign" ] && command -v zsh >/dev/null 2>&1; then
    val=""
    if val=$(ZSH="$OMZ_DIR" zsh -fc "$assign"'; print -r -- "$ZSH_CUSTOM"' 2>/dev/null); then
      if [ -n "$val" ]; then
        printf '%s\n' "$val"
        return 0
      fi
    fi
  fi
  printf '%s\n' "$OMZ_DIR/custom"
}

MODE=plain
if [ -f "$OMZ_DIR/oh-my-zsh.sh" ]; then
  OMZ_PLUGIN_DIR="$(omz_custom_dir)/plugins/$PLUGIN"
  if [ -z "$DIR" ] || [ "$DIR" = "$OMZ_PLUGIN_DIR" ]; then
    MODE=omz
    DIR=$OMZ_PLUGIN_DIR
  fi
fi
if [ -z "$DIR" ]; then
  DIR="$HOME/.zsh/$REPO_NAME"
fi

# True only for a checkout of this plugin, so we never update or delete anything else.
is_our_checkout() {
  if [ ! -d "$DIR/.git" ] || [ ! -f "$DIR/$PLUGIN.plugin.zsh" ]; then
    return 1
  fi
  url=""
  if ! url=$(git -C "$DIR" remote get-url origin 2>/dev/null); then
    return 1
  fi
  url=${url%/}
  url=${url%.git}
  want=${REPO_URL%/}
  want=${want%.git}
  if [ "$url" = "$want" ]; then
    return 0
  fi
  case $url in
    */"$REPO_NAME") return 0 ;;
  esac
  return 1
}

backup_rc() {
  cp -p "$ZSHRC" "$ZSHRC.bak-cbr.$(date +%Y%m%d%H%M%S)"
}

# Replace .zshrc with $1 only if it differs; keeps the original inode (and any symlink).
# Returns 1 (and discards $1) when nothing changed.
commit_rc() {
  if cmp -s "$1" "$ZSHRC"; then
    rm -f "$1"
    return 1
  fi
  backup_rc
  cat "$1" > "$ZSHRC"
  rm -f "$1"
  return 0
}

# Adds the plugin to the first plugins=(...) list (single- or multi-line), ignoring comments.
omz_enable() {
  if [ ! -f "$ZSHRC" ]; then
    say "no $ZSHRC found; add '$PLUGIN' to plugins=(...) yourself"
    return 0
  fi
  if awk -v p="$PLUGIN" '
      { line = $0; sub(/#.*/, "", line) }
      line ~ /^[[:space:]]*plugins=\(/ { inlist = 1 }
      inlist {
        n = split(line, w, /[[:space:]()=]+/)
        for (i = 1; i <= n; i++) { if (w[i] == p) { found = 1 } }
        if (line ~ /\)/) { exit }
      }
      END { exit found ? 0 : 1 }' "$ZSHRC"; then
    say "'$PLUGIN' already in plugins=(...)"
    return 0
  fi
  if ! grep -q '^[[:space:]]*plugins=(' "$ZSHRC"; then
    say "no plugins=(...) line in $ZSHRC; add '$PLUGIN' to it yourself"
    return 0
  fi
  tmp=$(mktemp "$ZSHRC.XXXXXX")
  awk -v p="$PLUGIN" '
    !done && /^[[:space:]]*plugins=\(/ {
      code = $0; sub(/#.*/, "", code)
      if (code ~ /\)/) { sub(/\)/, " " p ")") } else { print; print "  " p; done = 1; next }
      done = 1
    }
    { print }' "$ZSHRC" > "$tmp"
  if commit_rc "$tmp"; then
    say "added '$PLUGIN' to plugins=(...) in $ZSHRC"
  fi
}

omz_disable() {
  if [ ! -f "$ZSHRC" ]; then
    return 0
  fi
  tmp=$(mktemp "$ZSHRC.XXXXXX")
  awk -v p="$PLUGIN" '
    /^[[:space:]]*plugins=\(/ { inlist = 1 }
    inlist {
      line = $0
      if (line ~ "^[[:space:]]*" p "[[:space:]]*$") { next }
      while (match(line, "[[:space:](]" p "[[:space:])]")) {
        line = substr(line, 1, RSTART) substr(line, RSTART + RLENGTH - 1)
      }
      gsub(/\([[:space:]]+/, "(", line)
      gsub(/[[:space:]]+\)/, ")", line)
      $0 = line
      if ($0 ~ /\)/) { inlist = 0 }
    }
    { print }' "$ZSHRC" > "$tmp"
  if commit_rc "$tmp"; then
    say "removed '$PLUGIN' from plugins=(...) in $ZSHRC"
  fi
}

plain_enable() {
  line="if [ -f \"$DIR/$PLUGIN.plugin.zsh\" ]; then source \"$DIR/$PLUGIN.plugin.zsh\"; fi $MARKER"
  if [ -f "$ZSHRC" ]; then
    if grep -qF "$MARKER" "$ZSHRC"; then
      say "source line already in $ZSHRC"
      return 0
    fi
    backup_rc
  fi
  printf '\n%s\n' "$line" >> "$ZSHRC"
  say "added source line to $ZSHRC"
}

plain_disable() {
  if [ ! -f "$ZSHRC" ]; then
    return 0
  fi
  tmp=$(mktemp "$ZSHRC.XXXXXX")
  set +e
  grep -vF "$MARKER" "$ZSHRC" > "$tmp"
  rc=$?
  set -e
  if [ "$rc" -gt 1 ]; then
    rm -f "$tmp"
    die "failed to read $ZSHRC"
  fi
  if commit_rc "$tmp"; then
    say "removed source line from $ZSHRC"
  fi
}

if [ "$UNINSTALL" -eq 1 ]; then
  if [ -e "$DIR" ] && ! is_our_checkout; then
    die "$DIR is not a $REPO_NAME checkout; not removing it (nothing was changed)"
  fi
  if [ "$EDIT_RC" -eq 1 ]; then
    if [ "$MODE" = omz ]; then
      omz_disable
    else
      plain_disable
    fi
  fi
  if [ -e "$DIR" ]; then
    rm -rf "$DIR"
    say "removed $DIR"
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

GIT="git -c advice.detachedHead=false"

if [ -e "$DIR" ]; then
  if ! is_our_checkout; then
    die "$DIR exists and is not a $REPO_NAME checkout; remove it or pass --dir"
  fi
  say "updating $DIR"
  $GIT -C "$DIR" fetch --quiet --tags origin
  if [ -n "$REF" ]; then
    $GIT -C "$DIR" checkout --quiet "$REF"
  elif ! git -C "$DIR" symbolic-ref -q HEAD >/dev/null; then
    # Previously pinned to a tag: go back to following the default branch.
    git -C "$DIR" remote set-head origin -a >/dev/null
    def=$(git -C "$DIR" symbolic-ref --short refs/remotes/origin/HEAD)
    def=${def#origin/}
    $GIT -C "$DIR" checkout --quiet -B "$def" "origin/$def"
    say "was pinned; now following '$def'"
  fi
  if git -C "$DIR" symbolic-ref -q HEAD >/dev/null; then
    $GIT -C "$DIR" pull --quiet --ff-only
  else
    say "pinned to $(git -C "$DIR" describe --tags --always); re-run without --ref to follow the default branch"
  fi
else
  say "cloning into $DIR"
  mkdir -p "$(dirname "$DIR")"
  if [ -n "$REF" ]; then
    $GIT clone --quiet --branch "$REF" "$REPO_URL" "$DIR"
  else
    $GIT clone --quiet "$REPO_URL" "$DIR"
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
