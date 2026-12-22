#!/bin/bash
# tests/agent-key.test.sh - a key with a passphrase that is loaded in
# ssh-agent is found however many other keys the agent holds, and a key the
# agent does not hold is still refused. Intent: every step signs in without
# prompts, so a passphrase key must be in ssh-agent (SKILL.md, the SSH key).
#
# usage: tests/agent-key.test.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS="$HERE/../skills/headless/scripts"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }

# Stand-ins, so no real key or agent is involved: ssh-keygen says the key
# has a passphrase, and ssh-add -L prints $tmp/listing, or fails when the
# file is missing (no agent).
mkdir -p "$tmp/bin"
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/ssh-keygen"
printf '#!/bin/sh\n[ -f "%s" ] || exit 2\nexec cat "%s"\n' "$tmp/listing" "$tmp/listing" > "$tmp/bin/ssh-add"
chmod +x "$tmp/bin/ssh-keygen" "$tmp/bin/ssh-add"
blob=AAAAC3NzaC1lZDI1NTE5AAAAIEdMlNDNvVJcWDnU6aLrbZA0UBQHhZ9GXKw8K8JzG8sF
: > "$tmp/key"
echo "ssh-ed25519 $blob me@laptop" > "$tmp/key.pub"
"$SCRIPTS/linux/new-config.sh" "$tmp/config" --address example.invalid --login admin \
  --password-ref cmd:false --ssh-key "$tmp/key" > /dev/null

# others N: N unrelated agent keys, each with a long comment.
others() {
  local i=0 pad
  pad="$(printf '%2048s' '' | tr ' ' x)"
  while [ "$i" -lt "$1" ]; do
    echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOther${i}KeyBlobForTheTestOnly0000000000 $pad"
    i=$((i + 1))
  done
}
# load: load_config's verdict, "accepted" or its message.
load() {
  PATH="$tmp/bin:$PATH" /bin/bash -c '. "$1"; load_config "$2" > /dev/null; echo accepted' \
    probe "$SCRIPTS/mac/lib.sh" "$tmp/config" 2>&1 || true
}

{ echo "ssh-ed25519 $blob me@laptop"; others 2; } > "$tmp/listing"
[ "$(load)" = accepted ] && pass "a loaded key in a small agent listing" || fail "small listing: $(load)"

# About 200 KB after the match, more than any pipe holds.
{ echo "ssh-ed25519 $blob me@laptop"; others 100; } > "$tmp/listing"
[ "$(load)" = accepted ] && pass "a loaded key at the top of a large agent listing" || fail "large listing: $(load)"
{ others 100; echo "ssh-ed25519 $blob me@laptop"; } > "$tmp/listing"
[ "$(load)" = accepted ] && pass "a loaded key at the end of a large agent listing" || fail "large listing, key last: $(load)"

others 100 > "$tmp/listing"
case "$(load)" in
  *"has a passphrase and is not loaded in ssh-agent"*) pass "a key missing from a large agent listing is refused" ;;
  *) fail "missing key: $(load)" ;;
esac
rm -f "$tmp/listing"
case "$(load)" in
  *"has a passphrase and is not loaded in ssh-agent"*) pass "no agent: the key is refused" ;;
  *) fail "no agent: $(load)" ;;
esac

[ "$fails" -eq 0 ] || exit 1
