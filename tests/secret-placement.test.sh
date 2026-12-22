#!/bin/bash
# tests/secret-placement.test.sh - new-config.sh refuses an env file inside
# the config folder, for the Tailscale auth key as for the admin password,
# and stages nothing then. Intent: the config folder holds store references,
# never a secret, so it can be committed and shared (references/secrets.md,
# "Last resort: a private env file" and "A Tailscale auth key").
#
# usage: tests/secret-placement.test.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS="$HERE/../skills/headless/scripts"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }

# Synthetic values only: the repo's example public key (no private key is
# read), made-up secrets, and Git kept away from the user's own config.
export HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
mkdir -p "$HOME" "$tmp/private"
chmod 700 "$tmp/private"
: > "$tmp/private/key"
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMypJnmwSE7hhkQADVWGRLHsEeA6BU2Sj/TxykcHxHcP example-key' > "$tmp/private/key.pub"
ts_value=synthetic-not-a-real-auth-key
printf 'HEADLESS_PASSWORD=synthetic-admin-password\n' > "$tmp/private/admin.env"
printf 'TAILSCALE_KEY=%s\n' "$ts_value" > "$tmp/private/tail.env"
chmod 600 "$tmp/private/admin.env" "$tmp/private/tail.env"

# new_config PLATFORM CFG PASSWORD_REF TAILSCALE_KEY_REF: run new-config.sh.
new_config() {
  "$SCRIPTS/$1/new-config.sh" "$2" --address example.invalid --login admin \
    --ssh-key "$tmp/private/key" --password-ref "$3" --tailscale --tailscale-key-ref "$4" 2>&1
}
# staged CFG: the paths in CFG's Git index, one per line (none without a repo).
staged() { [ ! -d "$1/.git" ] || git -C "$1" ls-files; }

for p in linux mac windows; do
  # The Tailscale env file inside the config folder: refused, nothing staged.
  cfg="$tmp/$p-inside"
  mkdir -p "$cfg"
  cp "$tmp/private/tail.env" "$cfg/tail.env"
  if out="$(new_config "$p" "$cfg" "env:$tmp/private/admin.env:HEADLESS_PASSWORD" "env:$cfg/tail.env:TAILSCALE_KEY")"; then
    fail "$p: a Tailscale env file inside the config folder was accepted"
  else
    case "$out" in
      *"keep the env file outside the config folder"*) pass "$p: a Tailscale env file inside the config folder is refused" ;;
      *) fail "$p: Tailscale env file inside, message: $out" ;;
    esac
  fi
  [ -z "$(staged "$cfg")" ] && pass "$p: nothing is staged after the refusal" \
    || fail "$p: staged after the refusal: $(staged "$cfg" | tr '\n' ' ')"

  # The same reference given with ~/ is refused too.
  cfg="$HOME/$p-home"
  mkdir -p "$cfg"
  cp "$tmp/private/tail.env" "$cfg/tail.env"
  if new_config "$p" "$cfg" "env:$tmp/private/admin.env:HEADLESS_PASSWORD" "env:~/$p-home/tail.env:TAILSCALE_KEY" > /dev/null; then
    fail "$p: a ~/ Tailscale env file inside the config folder was accepted"
  else
    pass "$p: a ~/ Tailscale env file inside the config folder is refused"
  fi
  [ -z "$(staged "$cfg")" ] || fail "$p: staged after the ~/ refusal: $(staged "$cfg" | tr '\n' ' ')"

  # Outside the folder: accepted, only the reference recorded, no secret staged.
  cfg="$tmp/$p-outside"
  if out="$(new_config "$p" "$cfg" "env:$tmp/private/admin.env:HEADLESS_PASSWORD" "env:$tmp/private/tail.env:TAILSCALE_KEY")"; then
    pass "$p: a Tailscale env file outside the config folder is accepted"
  else
    fail "$p: Tailscale env file outside: $out"
  fi
  grep -qxF "TAILSCALE_KEY_REF=env:$tmp/private/tail.env:TAILSCALE_KEY" "$cfg/headless.env" \
    && pass "$p: headless.env records the reference" || fail "$p: headless.env: $(grep TAILSCALE "$cfg/headless.env" || true)"
  grep -qx settings.json <<< "$(staged "$cfg")" \
    && grep -qx headless.env <<< "$(staged "$cfg")" \
    && pass "$p: settings.json and headless.env are staged" || fail "$p: staged: $(staged "$cfg" | tr '\n' ' ')"
  if git -C "$cfg" grep --cached -qF "$ts_value"; then
    fail "$p: the Tailscale secret is in the index"
  else
    pass "$p: the Tailscale secret is not in the index"
  fi

  # The admin password env file inside the folder is still refused.
  cfg="$tmp/$p-password-inside"
  mkdir -p "$cfg"
  cp "$tmp/private/admin.env" "$cfg/admin.env"
  if new_config "$p" "$cfg" "env:$cfg/admin.env:HEADLESS_PASSWORD" "env:$tmp/private/tail.env:TAILSCALE_KEY" > /dev/null; then
    fail "$p: a password env file inside the config folder was accepted"
  else
    pass "$p: a password env file inside the config folder is still refused"
  fi
  [ -z "$(staged "$cfg")" ] || fail "$p: staged after the password refusal: $(staged "$cfg" | tr '\n' ' ')"
done

# Linux starts from no template, so its folder holds exactly these two.
[ "$(staged "$tmp/linux-outside" | tr '\n' ' ')" = "headless.env settings.json " ] \
  && pass "linux: only headless.env and settings.json are staged" \
  || fail "linux: staged: $(staged "$tmp/linux-outside" | tr '\n' ' ')"

[ "$fails" -eq 0 ] || exit 1
