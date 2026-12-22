#!/bin/bash
# tests/key-path.test.sh - the SSH key a config folder names is the same key
# whichever folder a later step runs from. Intent: a config folder that
# new-config.sh calls ready keeps working (the skill's config folder,
# SKILL.md).
#
# usage: tests/key-path.test.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS="$HERE/../skills/headless/scripts"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }

# A stand-in ssh-keygen: every key here has no passphrase. No real key,
# agent or machine is involved.
mkdir -p "$tmp/bin" "$tmp/creator/keys" "$tmp/elsewhere"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/ssh-keygen"
chmod +x "$tmp/bin/ssh-keygen"
: > "$tmp/creator/keys/key"
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEdMlNDNvVJcWDnU6aLrbZA0UBQHhZ9GXKw8K8JzG8sF me@laptop' > "$tmp/creator/keys/key.pub"
key="$(cd "$tmp/creator/keys" && pwd)/key"

# loaded_key PLATFORM CONFIG FROM: the SSH_KEY a step running in FROM uses.
loaded_key() {
  (cd "$3" && PATH="$tmp/bin:$PATH" /bin/bash -c '. "$1"; load_config "$2" > /dev/null; printf "%s\n" "$SSH_KEY"' \
    probe "$SCRIPTS/$1/lib.sh" "$2")
}

for p in mac linux windows; do
  for given in keys/key ./keys/key "$key"; do
    cfg="$tmp/config-$p-${given//\//_}"
    (cd "$tmp/creator" && "$SCRIPTS/$p/new-config.sh" "$cfg" --address example.invalid --login admin \
      --password-ref cmd:false --ssh-key "$given" > /dev/null)
    for from in "$tmp/creator" "$tmp/elsewhere"; do
      got="$(loaded_key "$p" "$cfg" "$from" 2>&1)" || true
      [ "$got" = "$key" ] && pass "$p: --ssh-key ${given#"$tmp"/} is the same key from ${from##*/}" \
        || fail "$p: --ssh-key ${given#"$tmp"/} from ${from##*/}: $got"
    done
  done
done

# A key under the home folder keeps its ~/ form, which moves with the home folder.
cfg="$tmp/config-home"
mkdir -p "$tmp/home/.ssh"
cp "$tmp/creator/keys/key" "$tmp/creator/keys/key.pub" "$tmp/home/.ssh/"
(cd "$tmp/elsewhere" && HOME="$tmp/home" "$SCRIPTS/linux/new-config.sh" "$cfg" --address example.invalid \
  --login admin --password-ref cmd:false --ssh-key '~/.ssh/key' > /dev/null)
grep -qx 'SSH_KEY=~/.ssh/key' "$cfg/headless.env" && pass "a ~/ key path is saved as given" \
  || fail "a ~/ key path: $(grep '^SSH_KEY=' "$cfg/headless.env")"

[ "$fails" -eq 0 ] || exit 1
