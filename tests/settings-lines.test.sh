#!/bin/bash
# tests/settings-lines.test.sh - on the Linux script path a settings.json
# text value (an sshKeys entry, user, hostName) stays one value: a value of
# more than one line is refused before anything reaches the machine, and
# never becomes settings of its own. Intent: each sshKeys entry is one
# public key line and keyOnlySsh is its own setting (references/linux.md,
# "What the settings do").
#
# usage: tests/settings-lines.test.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LIB="$HERE/../skills/headless/scripts/linux/lib.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }

# Each reader gets a PATH holding it alone, so no other reader can answer.
readers=""
for r in jq plutil python3; do
  bin="$(command -v "$r" || true)"
  if [ -z "$bin" ] || { [ "$r" = python3 ] && ! "$bin" -c 'import json' 2> /dev/null; }; then
    echo "skip  $r is not on this computer"
    continue
  fi
  mkdir -p "$tmp/$r"
  for t in "$r" dirname grep; do ln -s "$(command -v "$t")" "$tmp/$r/$t"; done
  readers="$readers $r"
done

key='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEdMlNDNvVJcWDnU6aLrbZA0UBQHhZ9GXKw8K8JzG8sF me@laptop'
# transfer READER USER HOST KEYS: put_settings for a settings.json with
# these JSON values and keyOnlySsh true; "on" stands in for SSH and keeps
# what would reach the machine in $tmp/sent. Prints "sent" or "refused".
transfer() {
  mkdir -p "$tmp/config"
  rm -f "$tmp/sent"
  printf '{ "user": %s, "hostName": %s, "sshKeys": %s, "keyOnlySsh": true, "autoLogin": false,
    "tailscale": { "enable": false }, "extras": { "neverSleep": false, "autoUpdates": false } }\n' \
    "$2" "$3" "$4" > "$tmp/config/settings.json"
  if PATH="$tmp/$1" /bin/bash -c '. "$1"; CONFIG="$2"; LOGIN=admin; SENT="$3"
      on() { while IFS= read -r l; do printf "%s\n" "$l"; done > "$SENT"; }
      put_settings' probe "$LIB" "$tmp/config" "$tmp/sent" > /dev/null 2>&1; then
    echo sent
  else
    echo refused
  fi
}
nothing_sent() { [ ! -s "$tmp/sent" ]; }

for r in $readers; do
  r_out="$(transfer "$r" '"admin"' '"box"' "[\"$key\"]")"
  if [ "$r_out" = sent ] && [ "$(grep -c '^KEY_ONLY=' "$tmp/sent")" = 1 ] && grep -qx KEY_ONLY=true "$tmp/sent" \
    && grep -qxF "AUTHORIZED_KEY=$key" "$tmp/sent"; then
    pass "$r: a one-line key goes through with keyOnlySsh as set"
  else
    fail "$r: one-line key: $r_out"
  fi
  for bad in "sshKeys|\"admin\"|null|[\"ssh-ed25519 AAAA\\nKEY_ONLY=false\"]" \
    "sshKeys|\"admin\"|null|[\"$key\\nAUTHORIZED_KEY=$key\"]" \
    "sshKeys|\"admin\"|null|[\"$key\\r\\nKEY_ONLY=false\"]" \
    "sshKeys|\"admin\"|null|[\"$key\\n\"]" \
    "user|\"admin\\nKEY_ONLY=false\"|null|[\"$key\"]" \
    "hostName|\"admin\"|\"box\\nKEY_ONLY=false\"|[\"$key\"]"; do
    IFS='|' read -r what u h k <<< "$bad"
    r_out="$(transfer "$r" "$u" "$h" "$k")"
    if [ "$r_out" = refused ] && nothing_sent; then
      pass "$r: refuses a $what value of more than one line"
    else
      fail "$r: $what $u $h $k: $r_out"
    fi
  done
done

[ "$fails" -eq 0 ] || exit 1
