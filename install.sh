#!/bin/sh
# Install (or update / uninstall) zsh-claude-bedrock.
#
#   curl -fsSL https://raw.githubusercontent.com/quinnjr/zsh-claude-bedrock/main/install.sh | sh
#   sh install.sh [--dir <path>] [--ref <branch|tag>] [--no-rc] [--uninstall]
#
# With oh-my-zsh it clones into $ZSH_CUSTOM/plugins/claude-bedrock and adds
# `claude-bedrock` to plugins=(...) in your .zshrc. Otherwise (or with a custom --dir)
# it clones into ~/.zsh/zsh-claude-bedrock and appends a `source` line to your .zshrc.
# Running it again updates the existing install wherever it is. Your stored profiles are
# never touched.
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

  --dir <path>   install location (default: the existing install, else
                 $ZSH_CUSTOM/plugins/claude-bedrock with oh-my-zsh, else
                 ~/.zsh/zsh-claude-bedrock). A location outside oh-my-zsh's plugin folder
                 is loaded with a `source` line.
  --ref <ref>    branch or tag to install (default: the repo's default branch; re-running
                 without --ref moves a pinned checkout back to it)
  --no-rc        don't edit your .zshrc
  --uninstall    remove the plugin and its .zshrc entries (stored profiles are kept)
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

# Absolute path with trailing slashes removed; the parent is resolved (.., symlinks)
# when it exists, so equal locations compare equal.
canon() {
  p=$1
  case $p in
    /*) ;;
    *)  p="$(pwd)/$p" ;;
  esac
  while [ "${p%/}" != "$p" ] && [ "$p" != "/" ]; do
    p=${p%/}
  done
  parent=$(dirname "$p")
  base=$(basename "$p")
  if [ -d "$parent" ]; then
    parent=$(cd "$parent" && pwd -P)
  fi
  if [ "$parent" = "/" ]; then
    printf '/%s\n' "$base"
  else
    printf '%s/%s\n' "$parent" "$base"
  fi
}

if [ -n "$DIR" ]; then
  DIR=$(canon "$DIR")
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
    # Newline (not ;) so a trailing comment on the assignment can't swallow the print.
    if val=$(ZSH="$OMZ_DIR" zsh -fc "$assign
print -r -- \"\$ZSH_CUSTOM\"" 2>/dev/null); then
      if [ -n "$val" ]; then
        printf '%s\n' "$val"
        return 0
      fi
    fi
  fi
  printf '%s\n' "$OMZ_DIR/custom"
}

# Plugin directory named by an existing marked source line, if any.
marker_dir() {
  if [ ! -f "$ZSHRC" ]; then
    return 0
  fi
  grep -F "$MARKER" "$ZSHRC" | tail -n 1 |
    sed -n "s|.*source \"\(.*\)/$PLUGIN\.plugin\.zsh\".*|\1|p"
}

HAVE_OMZ=0
OMZ_PLUGIN_DIR=""
if [ -f "$OMZ_DIR/oh-my-zsh.sh" ]; then
  HAVE_OMZ=1
  OMZ_PLUGIN_DIR=$(canon "$(omz_custom_dir)/plugins/$PLUGIN")
fi
MARKER_DIR=$(marker_dir)

if [ -z "$DIR" ]; then
  if [ -n "$MARKER_DIR" ]; then
    DIR=$MARKER_DIR
  elif [ "$HAVE_OMZ" -eq 1 ]; then
    DIR=$OMZ_PLUGIN_DIR
  else
    DIR=$(canon "$HOME/.zsh/$REPO_NAME")
  fi
fi
MODE=plain
if [ "$HAVE_OMZ" -eq 1 ] && [ "$DIR" = "$OMZ_PLUGIN_DIR" ]; then
  MODE=omz
fi

# True only for a checkout of this plugin, so we never update or delete anything else.
is_our_checkout() {
  d=$1
  if [ ! -d "$d/.git" ] || [ ! -f "$d/$PLUGIN.plugin.zsh" ]; then
    return 1
  fi
  url=""
  if ! url=$(git -C "$d" remote get-url origin 2>/dev/null); then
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

# Back up .zshrc once per run, before the first edit, so the backup is the original.
BACKED_UP=0
backup_rc() {
  if [ "$BACKED_UP" -eq 1 ]; then
    return 0
  fi
  if ! cp -p "$ZSHRC" "$ZSHRC.bak-cbr.$(date +%Y%m%d%H%M%S).$$"; then
    return 1
  fi
  BACKED_UP=1
}

# Replace .zshrc with $1 only if it differs; keeps the original inode (and any symlink).
# Returns 1 (and discards $1) when nothing changed.
commit_rc() {
  if cmp -s "$1" "$ZSHRC"; then
    rm -f "$1"
    return 1
  fi
  if ! backup_rc; then
    rm -f "$1"
    die "could not back up $ZSHRC; not editing it"
  fi
  if ! cat "$1" > "$ZSHRC"; then
    rm -f "$1"
    die "failed to write $ZSHRC"
  fi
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
      { code = $0; sub(/#.*/, "", code) }
      code ~ /^[[:space:]]*plugins=\(/ { inlist = 1 }
      inlist {
        n = split(code, w, /[[:space:]()=]+/)
        for (i = 1; i <= n; i++) { if (w[i] == p) { found = 1 } }
        if (code ~ /\)/) { exit }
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

# Removes the plugin from plugins=(...) wherever it appears in the list (start, middle or
# end of a line, any whitespace), leaving comments and untouched lines byte-for-byte.
omz_disable() {
  if [ ! -f "$ZSHRC" ]; then
    return 0
  fi
  tmp=$(mktemp "$ZSHRC.XXXXXX")
  awk -v p="$PLUGIN" '
    {
      code = $0; comment = ""
      if (match(code, /#/)) { comment = substr(code, RSTART); code = substr(code, 1, RSTART - 1) }
    }
    code ~ /^[[:space:]]*plugins=\(/ { inlist = 1 }
    inlist {
      closes = (code ~ /\)/)
      padded = " " code " "
      changed = 0
      while (match(padded, "[[:space:](]" p "[[:space:])]")) {
        padded = substr(padded, 1, RSTART) substr(padded, RSTART + RLENGTH - 1)
        changed = 1
      }
      if (closes) { inlist = 0 }
      if (changed) {
        code = substr(padded, 2, length(padded) - 2)
        gsub(/\([[:space:]]+/, "(", code)
        gsub(/[[:space:]]+\)/, ")", code)
        if (comment == "") { sub(/[[:space:]]+$/, "", code) }
        if (code ~ /^[[:space:]]*$/ && comment == "") { next }
        $0 = code comment
      }
    }
    { print }' "$ZSHRC" > "$tmp"
  if commit_rc "$tmp"; then
    say "removed '$PLUGIN' from plugins=(...) in $ZSHRC"
  fi
}

# Lines (with numbers) that source the plugin but were not written by this installer,
# e.g. from a manual install.
unmarked_lines() {
  if [ ! -f "$ZSHRC" ]; then
    return 0
  fi
  # Commented-out lines don't count. grep exits 1 when nothing matches; not an error here.
  if ! grep -nF "$PLUGIN.plugin.zsh" "$ZSHRC" | grep -vF "$MARKER" | grep -v '^[0-9]*:[[:space:]]*#'; then
    :
  fi
}

warn_unmarked() {
  found=$(unmarked_lines)
  if [ -n "$found" ]; then
    say "warning: $ZSHRC has line(s) sourcing the plugin that this installer did not add;"
    say "         $1:"
    printf '%s\n' "$found" | sed 's/^/           /'
  fi
}

plain_enable() {
  line="if [ -f \"$DIR/$PLUGIN.plugin.zsh\" ]; then source \"$DIR/$PLUGIN.plugin.zsh\"; fi $MARKER"
  if [ -f "$ZSHRC" ] && grep -qF "$MARKER" "$ZSHRC"; then
    if grep -qxF "$line" "$ZSHRC"; then
      say "source line already in $ZSHRC"
      return 0
    fi
    # Points somewhere else: replace the old line(s) in place of the first one.
    tmp=$(mktemp "$ZSHRC.XXXXXX")
    awk -v m="$MARKER" -v l="$line" '
      index($0, m) { if (!done) { print l; done = 1 }; next }
      { print }' "$ZSHRC" > "$tmp"
    if commit_rc "$tmp"; then
      say "updated source line in $ZSHRC"
    fi
    return 0
  fi
  if [ -n "$(unmarked_lines)" ]; then
    warn_unmarked "not adding another; make sure it points at $DIR"
    return 0
  fi
  if [ -f "$ZSHRC" ]; then
    if ! backup_rc; then
      die "could not back up $ZSHRC; not editing it"
    fi
  fi
  if ! printf '\n%s\n' "$line" >> "$ZSHRC"; then
    die "failed to write $ZSHRC"
  fi
  say "added source line to $ZSHRC"
}

plain_disable() {
  if [ ! -f "$ZSHRC" ]; then
    return 0
  fi
  tmp=$(mktemp "$ZSHRC.XXXXXX")
  # Drop marked lines, plus the blank line plain_enable put before each one.
  if ! awk -v m="$MARKER" '
      index($0, m) { if (pend && prev == "") { pend = 0 }; next }
      { if (pend) { print prev }; prev = $0; pend = 1 }
      END { if (pend) { print prev } }' "$ZSHRC" > "$tmp"; then
    rm -f "$tmp"
    die "failed to read $ZSHRC"
  fi
  if commit_rc "$tmp"; then
    say "removed source line from $ZSHRC"
  fi
}

if [ "$UNINSTALL" -eq 1 ]; then
  # Every place an install could be: the target, the source line's dir, oh-my-zsh's dir,
  # and the default plain location. Collected in "$@" so paths with spaces stay intact.
  DEFAULT_PLAIN_DIR=$(canon "$HOME/.zsh/$REPO_NAME")
  set --
  for d in "$DIR" "$MARKER_DIR" "$OMZ_PLUGIN_DIR" "$DEFAULT_PLAIN_DIR"; do
    if [ -z "$d" ] || [ ! -e "$d" ]; then
      continue
    fi
    if ! is_our_checkout "$d"; then
      if [ "$d" = "$DIR" ]; then
        die "$d is not a $REPO_NAME checkout; not removing it (nothing was changed)"
      fi
      continue
    fi
    dup=0
    for t in "$@"; do
      if [ "$t" = "$d" ]; then
        dup=1
      fi
    done
    if [ "$dup" -eq 0 ]; then
      set -- "$@" "$d"
    fi
  done
  if [ "$EDIT_RC" -eq 1 ]; then
    omz_disable
    plain_disable
    warn_unmarked "remove them, or new shells will report a missing file"
  fi
  for d in "$@"; do
    rm -rf "$d"
    say "removed $d"
  done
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
  if ! is_our_checkout "$DIR"; then
    die "$DIR exists and is not a $REPO_NAME checkout; remove it or pass --dir"
  fi
  say "updating $DIR"
  $GIT -C "$DIR" fetch --quiet --tags origin
  if [ -n "$REF" ]; then
    $GIT -C "$DIR" checkout --quiet "$REF"
  else
    # No --ref: follow the default branch, even if a tag or other branch was pinned before.
    git -C "$DIR" remote set-head origin -a >/dev/null
    def=$(git -C "$DIR" symbolic-ref --short refs/remotes/origin/HEAD)
    def=${def#origin/}
    cur=""
    if ! cur=$(git -C "$DIR" symbolic-ref --short -q HEAD); then
      cur=""
    fi
    if [ "$cur" != "$def" ]; then
      $GIT -C "$DIR" checkout --quiet -B "$def" "origin/$def"
      say "now following '$def'"
    fi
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
  # Enable for the chosen mode and drop the other mode's entry, so it never loads twice.
  if [ "$MODE" = omz ]; then
    plain_disable
    omz_enable
    warn_unmarked "remove them, or the plugin will load twice"
  else
    omz_disable
    plain_enable
  fi
fi

say "installed. Open a new shell (or run: exec zsh), then try: cbr help"
