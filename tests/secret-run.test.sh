#!/bin/bash
# tests/secret-run.test.sh - the secret helper hands the password to the
# command on a descriptor, never prints it, and refuses an env file others
# can read. Intent: the password sits in a secret store the agent never
# reads directly (the skill's password handling, references/secrets.md).
#
# usage: tests/secret-run.test.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
RUN="$HERE/../skills/headless/scripts/secret-run.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }

# A password with the characters that break naive quoting.
pw="c0rrect horse \$HOME 'q' \"d\" \\ ;|&"
printf 'OTHER=x\nHEADLESS_PASSWORD=%s\n' "$pw" > "$tmp/secrets.env"
chmod 600 "$tmp/secrets.env"
reader="$tmp/reader.sh"
printf '#!/bin/bash\nIFS= read -r got <&3 || true\n[ "$got" = "$1" ] && echo match || echo mismatch\n' > "$reader"
chmod +x "$reader"

out="$("$RUN" "env:$tmp/secrets.env:HEADLESS_PASSWORD" -- "$reader" "$pw" 2>&1)"
[ "$out" = match ] && pass "env store delivers the exact password on descriptor 3" || fail "env store: $out"

printf 'HEADLESS_PASSWORD="%s"\n' "$pw" > "$tmp/quoted.env"; chmod 600 "$tmp/quoted.env"
out="$("$RUN" "env:$tmp/quoted.env:HEADLESS_PASSWORD" -- "$reader" "$pw" 2>&1)"
[ "$out" = match ] && pass "env store strips surrounding quotes" || fail "env store quotes: $out"

chmod 644 "$tmp/secrets.env"
if out="$("$RUN" "env:$tmp/secrets.env:HEADLESS_PASSWORD" -- "$reader" "$pw" 2>&1)"; then
  fail "env store accepted a file others can read"
else
  printf '%s' "$out" | grep -q 'can be read by others' && pass "env store refuses a file others can read" || fail "refusal message: $out"
fi
chmod 600 "$tmp/secrets.env"

out="$("$RUN" "cmd:sed -n 's/^HEADLESS_PASSWORD=//p' '$tmp/secrets.env'" -- "$reader" "$pw" 2>&1)"
[ "$out" = match ] && pass "command store delivers the password" || fail "command store: $out"

out="$("$RUN" "env:$tmp/secrets.env:HEADLESS_PASSWORD" -- "$RUN" --fd 4 "cmd:printf tskey-test" -- \
  /bin/bash -c 'IFS= read -r a <&3; IFS= read -r b <&4; [ "$b" = tskey-test ] && [ -n "$a" ] && echo both' 2>&1)"
[ "$out" = both ] && pass "two secrets on descriptors 3 and 4" || fail "two secrets: $out"

# A store command that prints something and then fails is a failed lookup:
# the step gets nothing on the descriptor, and the shared password reader
# stops with its "no password" message instead of carrying on.
LIB="$HERE/../skills/headless/scripts/mac/lib.sh"
consumer='. "$1"; PASSWORD_REF=cmd:fixture; read_password; echo consumer-accepted'
status=0
out="$("$RUN" "cmd:printf probe-data; exit 7" -- /bin/bash -c "$consumer" consumer "$LIB" 2>&1)" || status=$?
if [ "$status" -ne 0 ] && [[ "$out" == *'no password for cmd:fixture'* ]] \
  && [[ "$out" != *consumer-accepted* ]] && [[ "$out" != *probe-data* ]]; then
  pass "a store command that prints and then fails gives the step nothing"
else
  fail "failed store command with output: status $status: $out"
fi
out="$("$RUN" "cmd:printf probe-data" -- /bin/bash -c "$consumer" consumer "$LIB" 2>&1)"
[ "$out" = consumer-accepted ] && pass "a store command that succeeds still reaches the reader" || fail "succeeding store command: $out"
status=0
out="$("$RUN" "cmd:exit 7" -- /bin/bash -c "$consumer" consumer "$LIB" 2>&1)" || status=$?
[ "$status" -ne 0 ] && [[ "$out" == *'no password for cmd:fixture'* ]] \
  && pass "a store command that fails silently still stops the reader" || fail "silent failing store command: status $status: $out"
status=0
"$RUN" "cmd:printf probe-data" -- /bin/bash -c 'IFS= read -r got <&3; exit 9' > /dev/null 2>&1 || status=$?
[ "$status" = 9 ] && pass "the step's own exit status comes back" || fail "step exit status: $status"
# The bytes arrive exactly, trailing newlines included.
out="$("$RUN" "cmd:printf 'a b\\n\\n'" -- /bin/bash -c 'od -An -c <&3 | tr -d " \n"' 2>&1)"
[ "$out" = 'ab\n\n' ] && pass "a succeeding store command's bytes arrive unchanged" || fail "bytes on the descriptor: $out"

# Nothing the helper itself prints may hold the password.
all="$("$RUN" "env:$tmp/secrets.env:HEADLESS_PASSWORD" -- /usr/bin/true 2>&1; "$RUN" "env:$tmp/secrets.env:NOPE" -- /usr/bin/true 2>&1 || true)"
printf '%s' "$all" | grep -qF "$pw" && fail "helper output holds the password" || pass "helper output never holds the password"

[ "$fails" -eq 0 ] || exit 1
