#!/bin/bash
# tests/settings-booleans.test.sh - the Linux script path reads each
# true/false setting of settings.json the same way whichever JSON reader
# this computer has (jq, plutil or python3), and refuses a value that is not
# a JSON true or false. Intent: settings.json means the same for NixOS and
# the script (references/linux.md, "What the settings do").
#
# usage: tests/settings-booleans.test.sh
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
  ln -s "$bin" "$tmp/$r/$r"
  ln -s "$(command -v dirname)" "$tmp/$r/dirname"
  readers="$readers $r"
done

# render READER JSON-FRAGMENT: settings_env's output for a settings.json
# with the fragment's settings, or "refused: MESSAGE".
render() {
  mkdir -p "$tmp/config"
  printf '{ "user": "admin", "hostName": null, "sshKeys": [], %s }\n' "$2" > "$tmp/config/settings.json"
  local out
  if out="$(PATH="$tmp/$1" /bin/bash -c '. "$1"; CONFIG="$2"; settings_env' probe "$LIB" "$tmp/config" 2>&1)"; then
    printf '%s\n' "$out"
  else
    printf 'refused: %s\n' "$out"
  fi
}
# line READER FRAGMENT KEY: the KEY= line of render, or its refusal.
line() { render "$1" "$2" | grep -e "^$3=" -e '^refused' || true; }

for r in $readers; do
  [ "$(line "$r" '"tailscale": { "enable": true }' TAILSCALE)" = TAILSCALE=true ] \
    && pass "$r: tailscale.enable true" || fail "$r: tailscale.enable true: $(line "$r" '"tailscale": { "enable": true }' TAILSCALE)"
  [ "$(line "$r" '"tailscale": { "enable": false }' TAILSCALE)" = TAILSCALE=false ] \
    && pass "$r: tailscale.enable false" || fail "$r: tailscale.enable false"
  [ "$(line "$r" '"keyOnlySsh": false' KEY_ONLY)" = KEY_ONLY=false ] \
    && pass "$r: keyOnlySsh false" || fail "$r: keyOnlySsh false"
  # Missing or null: the documented defaults (references/linux.md).
  out="$(render "$r" '"extras": {}')"
  grep -qx KEY_ONLY=true <<< "$out" && grep -qx AUTO_LOGIN=true <<< "$out" \
    && grep -qx TAILSCALE=false <<< "$out" && grep -qx NEVER_SLEEP=true <<< "$out" \
    && grep -qx AUTO_UPDATES=true <<< "$out" \
    && pass "$r: missing settings take their defaults" || fail "$r: defaults: $out"
  [ "$(line "$r" '"keyOnlySsh": null, "tailscale": { "enable": null }' KEY_ONLY)" = KEY_ONLY=true ] \
    && [ "$(line "$r" '"tailscale": { "enable": null }' TAILSCALE)" = TAILSCALE=false ] \
    && pass "$r: null takes the default" || fail "$r: null"
  out="$(render "$r" '"tailscale": null, "extras": null')"
  grep -qx TAILSCALE=false <<< "$out" && grep -qx NEVER_SLEEP=true <<< "$out" \
    && grep -qx AUTO_UPDATES=true <<< "$out" \
    && pass "$r: null tailscale and extras take the defaults" || fail "$r: null tailscale and extras: $out"
  # Not a JSON boolean: refused, naming the setting.
  for bad in '"tailscale": { "enable": "false" }|tailscale.enable' '"tailscale": { "enable": "true" }|tailscale.enable' \
    '"keyOnlySsh": "false"|keyOnlySsh' '"autoLogin": 0|autoLogin' '"extras": { "neverSleep": "no" }|extras.neverSleep' \
    '"extras": { "autoUpdates": "" }|extras.autoUpdates' '"tailscale": true|tailscale.enable' \
    '"tailscale": "false"|tailscale.enable' '"extras": "x"|extras.neverSleep' '"extras": [true]|extras.neverSleep'; do
    out="$(render "$r" "${bad%|*}")"
    case "$out" in
      "refused: "*"${bad##*|} must be true or false"*) pass "$r: refuses ${bad%|*}" ;;
      *) fail "$r: ${bad%|*}: $out" ;;
    esac
  done
done

[ "$fails" -eq 0 ] || exit 1
