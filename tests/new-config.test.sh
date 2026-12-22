#!/bin/bash
# tests/new-config.test.sh - new-config.sh on every platform writes a
# settings.json that is valid JSON, or stops before writing one. Intent: a
# config folder that new-config.sh calls ready is usable by the next step
# (the skill's config folder, SKILL.md).
#
# usage: tests/new-config.test.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS="$HERE/../skills/headless/scripts"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }

# json_ok FILE: FILE parses as JSON, by a parser other than the scripts'.
json_ok() { python3 -c 'import json, sys; json.load(open(sys.argv[1]))' "$1" 2> /dev/null; }

blob=AAAAC3NzaC1lZDI1NTE5AAAAIEdMlNDNvVJcWDnU6aLrbZA0UBQHhZ9GXKw8K8JzG8sF
# case_run PLATFORM NAME COMMENT: new-config.sh with a key whose comment is COMMENT.
# Prints ok when it made valid JSON, refused when it stopped without
# leaving a settings.json, broken otherwise.
case_run() {
  local key="$tmp/key-$1-$2" dir="$tmp/config-$1-$2"
  : > "$key"
  printf 'ssh-ed25519 %s %s\n' "$blob" "$3" > "$key.pub"
  if "$SCRIPTS/$1/new-config.sh" "$dir" --address example.invalid --login admin \
    --password-ref cmd:false --ssh-key "$key" > /dev/null 2>&1; then
    json_ok "$dir/settings.json" && echo ok || echo broken
  else
    [ ! -e "$dir/settings.json" ] && echo refused || echo broken
  fi
}

for p in mac linux windows; do
  r="$(case_run "$p" plain 'me@laptop')"
  [ "$r" = ok ] && pass "$p: a plain key comment makes valid settings.json" || fail "$p plain comment: $r"
  r="$(case_run "$p" tab "$(printf 'test\tcomment')")"
  [ "$r" = refused ] && pass "$p: a tab in the key comment is refused before settings.json" || fail "$p tab comment: $r"
  r="$(case_run "$p" cr "$(printf 'test\rcomment')")"
  [ "$r" = refused ] && pass "$p: a carriage return in the key comment is refused" || fail "$p carriage return comment: $r"
done

[ "$fails" -eq 0 ] || exit 1
