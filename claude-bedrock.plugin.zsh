# claude-bedrock.plugin.zsh: switch Claude Code onto Amazon Bedrock with a stored AWS profile/region.
#
# Run `cbr help` for usage.
#
# Profiles live in ${CLAUDE_BEDROCK_HOME:-~/.config/claude-bedrock}/profiles,
# one per line: name<TAB>aws-profile<TAB>region<TAB>model(optional)

: ${CLAUDE_BEDROCK_HOME:=${XDG_CONFIG_HOME:-$HOME/.config}/claude-bedrock}
typeset -ga _CBR_VARS=(CLAUDE_CODE_USE_BEDROCK AWS_PROFILE AWS_REGION ANTHROPIC_MODEL)

_cbr_usage() {
  cat <<'USAGE'
Usage:
  cbr add <name> <aws-profile> <aws-region> [model]   store (or replace) a profile
  cbr rm|remove <name>                                delete a stored profile
  cbr ls|list                                         list stored profiles (* = default)
  cbr default <name>                                  set the profile `cbr on` uses with no name
  cbr on [name]                                       export CLAUDE_CODE_USE_BEDROCK=1 + AWS_PROFILE/AWS_REGION (+ ANTHROPIC_MODEL)
  cbr off                                             turn Bedrock off and restore the previous values
  cbr [status]                                        show what is currently set
  cbr help                                            show this help
USAGE
}

_cbr_file()    { print -r -- "$CLAUDE_BEDROCK_HOME/profiles"; }
_cbr_default() { print -r -- "$CLAUDE_BEDROCK_HOME/default"; }

# Prints the default profile name (first line of the default file, CR stripped).
_cbr_default_name() {
  emulate -L zsh
  local d=""
  if [[ ! -f "$(_cbr_default)" ]]; then
    return 1
  fi
  if ! IFS= read -r d < "$(_cbr_default)"; then
    if [[ -z $d ]]; then
      return 1
    fi
  fi
  print -r -- "${d%$'\r'}"
}

_cbr_ensure() {
  emulate -L zsh
  mkdir -p -- "$CLAUDE_BEDROCK_HOME"
  if [[ ! -e "$(_cbr_file)" ]]; then
    : > "$(_cbr_file)"
  fi
}

# Reads the profiles file line by line (tolerating a missing final newline);
# prints each line as-is.
_cbr_lines() {
  emulate -L zsh
  local line
  if [[ ! -f "$(_cbr_file)" ]]; then
    return 0
  fi
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%$'\r'}
    if [[ -n $line ]]; then
      print -r -- "$line"
    fi
  done < "$(_cbr_file)"
}

_cbr_names() {
  emulate -L zsh
  local line
  for line in "${(@f)$(_cbr_lines)}"; do
    if [[ -n $line ]]; then
      print -r -- "${line%%$'\t'*}"
    fi
  done
}

# Prints the stored line for <name>; returns 1 if not found.
_cbr_lookup() {
  emulate -L zsh
  local name=$1 line
  for line in "${(@f)$(_cbr_lines)}"; do
    if [[ -n $line && ${line%%$'\t'*} == "$name" ]]; then
      print -r -- "$line"
      return 0
    fi
  done
  return 1
}

# Remember a var's state from before the first `cbr on` so `cbr off` can restore it.
# Encoding: "unset", "set:<value>" (plain shell var) or "setx:<value>" (exported).
_cbr_save() {
  emulate -L zsh
  local var=$1
  if (( ${+parameters[_CBR_SAVED_$var]} )); then
    return 0
  fi
  if (( ${+parameters[$var]} )); then
    if [[ ${parameters[$var]} == *-export* ]]; then
      typeset -g "_CBR_SAVED_$var=setx:${(P)var}"
    else
      typeset -g "_CBR_SAVED_$var=set:${(P)var}"
    fi
  else
    typeset -g "_CBR_SAVED_$var=unset"
  fi
}

_cbr_restore() {
  emulate -L zsh
  local var=$1 saved_name="_CBR_SAVED_$1"
  if (( ! ${+parameters[$saved_name]} )); then
    return 0
  fi
  local saved=${(P)saved_name}
  case $saved in
    setx:*)
      export "$var=${saved#setx:}"
      ;;
    set:*)
      unset "$var"
      typeset -g "$var=${saved#set:}"
      ;;
    *)
      unset "$var"
      ;;
  esac
  unset "$saved_name"
}

# Rewrites the profiles file without <name>, optionally appending <newline>.
# Writes via a temp file in the same directory, then renames over the resolved
# target so a symlinked profiles file stays a symlink.
_cbr_rewrite() {
  emulate -L zsh
  local name=$1 newline=${2-} target tmp line content
  local -a out=()
  target=${$(_cbr_file):A}
  # Read first and abort on failure, so an unreadable file is never replaced
  # by an (apparently) empty one.
  if ! content=$(_cbr_lines); then
    return 1
  fi
  for line in "${(@f)content}"; do
    if [[ -n $line && ${line%%$'\t'*} != "$name" ]]; then
      out+=("$line")
    fi
  done
  if [[ -n $newline ]]; then
    out+=("$newline")
  fi
  if ! tmp=$(mktemp "${target:h}/.profiles.XXXXXX"); then
    return 1
  fi
  # Copy the target first so the rewrite keeps its mode (portable; no chmod --reference),
  # then truncate-and-write, which preserves that mode.
  if [[ -e $target ]]; then
    cp -p -- "$target" "$tmp" 2>/dev/null
  fi
  if (( ${#out} )); then
    if ! print -rl -- "${out[@]}" > "$tmp"; then
      rm -f -- "$tmp"
      return 1
    fi
  elif ! : > "$tmp"; then
    rm -f -- "$tmp"
    return 1
  fi
  if ! mv -f -- "$tmp" "$target"; then
    rm -f -- "$tmp"
    return 1
  fi
}

cbr() {
  emulate -L zsh
  local cmd=${1:-status}
  if (( $# )); then
    shift
  fi

  case $cmd in
    add)
      if (( $# < 3 || $# > 4 )); then
        print -u2 "usage: cbr add <name> <aws-profile> <aws-region> [model]"
        return 2
      fi
      local name=$1 profile=$2 region=$3 model=${4-} f
      if [[ -z $name || $name == *[[:space:]]* ]]; then
        print -u2 "cbr: profile name must be non-empty with no whitespace"
        return 2
      fi
      if [[ -z $profile || -z $region ]]; then
        print -u2 "cbr: aws-profile and aws-region must be non-empty"
        return 2
      fi
      for f in "$profile" "$region" "$model"; do
        if [[ $f == *[$'\t\n\r']* ]]; then
          print -u2 "cbr: fields may not contain tabs or newlines"
          return 2
        fi
      done
      if (( ${+commands[aws]} )) && ! aws configure list-profiles 2>/dev/null | grep -qxF -- "$profile"; then
        print -ru2 -- "cbr: warning: AWS profile '$profile' not found in your AWS config"
      fi
      _cbr_ensure
      if ! _cbr_rewrite "$name" "$name"$'\t'"$profile"$'\t'"$region"$'\t'"$model"; then
        print -ru2 -- "cbr: failed to write $(_cbr_file)"
        return 1
      fi
      if [[ ! -s "$(_cbr_default)" ]]; then
        if ! print -r -- "$name" > "$(_cbr_default)"; then
          print -ru2 -- "cbr: warning: profile saved, but failed to write $(_cbr_default)"
        fi
      fi
      print -r -- "cbr: saved '$name' -> profile=$profile region=$region${model:+ model=$model}"
      ;;

    rm|remove)
      if (( $# != 1 )); then
        print -u2 "usage: cbr rm <name>"
        return 2
      fi
      if ! _cbr_lookup "$1" >/dev/null; then
        print -ru2 -- "cbr: no profile named '$1'"
        return 1
      fi
      if ! _cbr_rewrite "$1"; then
        print -ru2 -- "cbr: failed to write $(_cbr_file)"
        return 1
      fi
      if [[ "$(_cbr_default_name)" == "$1" ]]; then
        rm -f -- "$(_cbr_default)"
      fi
      print -r -- "cbr: removed '$1'"
      ;;

    ls|list)
      local -a lines=("${(@f)$(_cbr_lines)}")
      lines=(${lines:#})
      if (( ! ${#lines} )); then
        print "cbr: no stored profiles (add one with: cbr add <name> <aws-profile> <region> [model])"
        return 0
      fi
      local def line mark
      local -a f
      def=$(_cbr_default_name)
      for line in "${lines[@]}"; do
        f=("${(@ps:\t:)line}")
        mark=" "
        if [[ ${f[1]} == "$def" ]]; then
          mark="*"
        fi
        printf '%s %-16s profile=%-20s region=%-14s%s\n' \
          "$mark" "${f[1]}" "${f[2]-}" "${f[3]-}" "${f[4]:+model=${f[4]}}"
      done
      ;;

    default)
      if (( $# != 1 )); then
        print -u2 "usage: cbr default <name>"
        return 2
      fi
      if ! _cbr_lookup "$1" >/dev/null; then
        print -ru2 -- "cbr: no profile named '$1'"
        return 1
      fi
      _cbr_ensure
      if ! print -r -- "$1" > "$(_cbr_default)"; then
        print -ru2 -- "cbr: failed to write $(_cbr_default)"
        return 1
      fi
      print -r -- "cbr: default is now '$1'"
      ;;

    on)
      if (( $# > 1 )); then
        print -u2 "usage: cbr on [name]"
        return 2
      fi
      local name=${1-}
      if [[ -z $name ]]; then
        name=$(_cbr_default_name)
      fi
      if [[ -z $name ]]; then
        print -u2 "cbr: no name given and no default set (see: cbr ls)"
        return 2
      fi
      local line v
      if ! line=$(_cbr_lookup "$name"); then
        print -ru2 -- "cbr: no profile named '$name'"
        return 1
      fi
      local -a f=("${(@ps:\t:)line}")
      local n=${f[1]} p=${f[2]-} r=${f[3]-} m=${f[4]-}
      if [[ -z $p || -z $r ]]; then
        print -ru2 -- "cbr: profile '$name' is missing its aws-profile or region; fix it with cbr add"
        return 1
      fi

      for v in "${_CBR_VARS[@]}"; do
        _cbr_save "$v"
      done

      export CLAUDE_CODE_USE_BEDROCK=1
      export AWS_PROFILE=$p
      export AWS_REGION=$r
      if [[ -n $m ]]; then
        export ANTHROPIC_MODEL=$m
      else
        # Don't carry over a model from a previously active profile.
        _cbr_restore ANTHROPIC_MODEL
        _cbr_save ANTHROPIC_MODEL
      fi
      typeset -g CBR_ACTIVE=$n
      print -r -- "cbr: Bedrock ON ($n) profile=$p region=$r${m:+ model=$m}"
      ;;

    off)
      local v
      if (( ! ${+parameters[_CBR_SAVED_CLAUDE_CODE_USE_BEDROCK]} )); then
        if (( ${+parameters[CLAUDE_CODE_USE_BEDROCK]} )); then
          unset CLAUDE_CODE_USE_BEDROCK
          print "cbr: Bedrock OFF (was not enabled by cbr in this shell; AWS_* left untouched)"
        else
          print "cbr: Bedrock is already off"
        fi
        return 0
      fi
      for v in "${_CBR_VARS[@]}"; do
        _cbr_restore "$v"
      done
      unset CBR_ACTIVE
      if [[ -n ${CLAUDE_CODE_USE_BEDROCK-} && $CLAUDE_CODE_USE_BEDROCK != (0|false) ]]; then
        print -r -- "cbr: previous env restored (CLAUDE_CODE_USE_BEDROCK=$CLAUDE_CODE_USE_BEDROCK was already set before cbr on)"
      else
        print "cbr: Bedrock OFF"
      fi
      ;;

    status)
      if [[ -n ${CLAUDE_CODE_USE_BEDROCK-} && ${CLAUDE_CODE_USE_BEDROCK} != (0|false) ]]; then
        print -r -- "Bedrock: ON${CBR_ACTIVE:+ ($CBR_ACTIVE)}"
      else
        print "Bedrock: off"
      fi
      local v
      for v in "${_CBR_VARS[@]}"; do
        if (( ${+parameters[$v]} )); then
          print -r -- "  $v=${(P)v}"
        else
          print -r -- "  $v=<unset>"
        fi
      done
      ;;

    -h|--help|help)
      _cbr_usage
      ;;

    *)
      print -ru2 -- "cbr: unknown command '$cmd' (try: cbr help)"
      return 2
      ;;
  esac
}

_cbr_complete() {
  emulate -L zsh
  if (( CURRENT == 2 )); then
    local -a cmds=(
      'on:enable Bedrock with a stored profile'
      'off:disable Bedrock and restore previous env'
      'status:show current settings'
      'ls:list stored profiles'
      'add:store a profile'
      'rm:remove a stored profile'
      'default:set the default profile'
      'help:show usage'
    )
    _describe 'command' cmds
  elif (( CURRENT == 3 )); then
    case ${words[2]} in
      on|rm|remove|default)
        local -a names=("${(@f)$(_cbr_names)}")
        names=(${names:#})
        compadd -a names
        ;;
    esac
  elif (( CURRENT == 4 )) && [[ ${words[2]} == add ]]; then
    local -a awsprofiles=("${(@f)$(aws configure list-profiles 2>/dev/null)}")
    awsprofiles=(${awsprofiles:#})
    compadd -a awsprofiles
  fi
}
if (( ${+functions[compdef]} )); then
  compdef _cbr_complete cbr
fi
