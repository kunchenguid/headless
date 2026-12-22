# shellcheck shell=bash disable=SC2034
# lib.sh - shared by the Linux step scripts beside it; sourced, not run.
# It builds on the Mac steps' lib.sh (headless.env, the SSH options, the
# first sign-in and the password plumbing are the same on both) and adds
# what differs on Linux.
# shellcheck source=skills/headless/scripts/mac/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../mac/lib.sh"
REMOTE_SRC="$SCRIPTS/linux/remote"
# NixOS puts nix on the system profile; the flags work without any setting.
NIXOS_NIX="/run/current-system/sw/bin/nix --extra-experimental-features 'nix-command flakes'"

# os_kind: "nixos" when the machine runs NixOS, otherwise its os-release ID.
os_kind() { on '. /etc/os-release && printf "%s\n" "$ID"'; }

# settings_env: settings.json of the config folder as the KEY=value lines
# the machine's remote scripts read (/etc/headless/settings.env), with every
# value checked. It reads JSON with jq, plutil (every Mac) or python3,
# whichever this computer has first (on a Mac without the developer tools,
# even asking python3 opens an install prompt). A true/false setting must be
# a JSON true or false; missing or null means its default, and anything
# else (such as the string "false") is refused, whichever reader runs.
settings_env() {
  local json="$CONFIG/settings.json" raw
  [ -f "$json" ] || die "$CONFIG has no settings.json; run new-config.sh first"
  if command -v jq > /dev/null; then
    raw="$(jq -r 'def b(d; n): if . == null then d elif type == "boolean" then . else "not-true-or-false:\(n)" end;
      def f(k): if type == "object" then .[k] elif . == null then null else "" end;
      "USER_NAME=\(.user // "")",
      "HOST_NAME=\(.hostName // "")",
      "KEY_ONLY=\(.keyOnlySsh | b(true; "keyOnlySsh"))",
      "AUTO_LOGIN=\(.autoLogin | b(true; "autoLogin"))",
      "TAILSCALE=\(.tailscale | f("enable") | b(false; "tailscale.enable"))",
      "NEVER_SLEEP=\(.extras | f("neverSleep") | b(true; "extras.neverSleep"))",
      "AUTO_UPDATES=\(.extras | f("autoUpdates") | b(true; "extras.autoUpdates"))",
      ((.sshKeys // [])[] | "AUTHORIZED_KEY=\(.)")' "$json")" || die "settings.json is not valid JSON"
  elif command -v plutil > /dev/null; then
    p() { plutil -extract "$1" raw -o - "$json" 2> /dev/null; }
    pb() {
      local t=dictionary
      # A missing setting fails (with its message on standard output); null is (any).
      case "$1" in *.*) t="$(plutil -type "${1%.*}" "$json" 2> /dev/null)" || t=missing ;; esac
      case "$t" in
        dictionary) t="$(plutil -type "$1" "$json" 2> /dev/null)" || t=missing ;;
        missing | '(any)') ;;
        *) t=other ;;
      esac
      case "$t" in
        bool) p "$1" ;;
        missing | '(any)') echo "$2" ;;
        *) echo "not-true-or-false:$1" ;;
      esac
    }
    raw="USER_NAME=$(p user)
HOST_NAME=$(p hostName)
KEY_ONLY=$(pb keyOnlySsh true)
AUTO_LOGIN=$(pb autoLogin true)
TAILSCALE=$(pb tailscale.enable false)
NEVER_SLEEP=$(pb extras.neverSleep true)
AUTO_UPDATES=$(pb extras.autoUpdates true)"
    local i=0 k
    while k="$(p "sshKeys.$i")" && [ -n "$k" ]; do raw="$raw
AUTHORIZED_KEY=$k"; i=$((i + 1)); done
  elif command -v python3 > /dev/null && python3 -c 'import json' 2> /dev/null; then
    raw="$(python3 - "$json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
def b(v, d, n):
    if v is None:
        v = d
    if not isinstance(v, bool):
        return "not-true-or-false:" + n
    return "true" if v else "false"
def f(p, k):
    p = s.get(p)
    if isinstance(p, dict):
        return p.get(k)
    return None if p is None else ""
print("USER_NAME=" + str(s.get("user", "")))
print("HOST_NAME=" + (s.get("hostName") or ""))
print("KEY_ONLY=" + b(s.get("keyOnlySsh"), True, "keyOnlySsh"))
print("AUTO_LOGIN=" + b(s.get("autoLogin"), True, "autoLogin"))
print("TAILSCALE=" + b(f("tailscale", "enable"), False, "tailscale.enable"))
print("NEVER_SLEEP=" + b(f("extras", "neverSleep"), True, "extras.neverSleep"))
print("AUTO_UPDATES=" + b(f("extras", "autoUpdates"), True, "extras.autoUpdates"))
for k in s.get("sshKeys", []):
    print("AUTHORIZED_KEY=" + k)
PY
)" || die "settings.json is not valid JSON"
  else
    die "reading settings.json needs python3, jq or plutil on this computer"
  fi
  # Only plain values reach the machine, where root reads them.
  printf '%s\n' "$raw" | while IFS= read -r line; do
    case "$line" in
      USER_NAME=*) [[ "${line#*=}" =~ ^[a-z_][a-z0-9_-]*$ ]] || die "settings.json: user is not a plain account name" ;;
      HOST_NAME=*) [[ "${line#*=}" =~ ^([A-Za-z0-9][A-Za-z0-9-]{0,62})?$ ]] || die "settings.json: hostName must be letters, digits and dashes" ;;
      AUTHORIZED_KEY=*) [[ "${line#*=}" =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp[0-9]+|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com)\ [A-Za-z0-9+/=]+(\ [[:print:]]*)?$ ]] \
        || die "settings.json: an sshKeys entry is not a plain public key line" ;;
      *=true | *=false) ;;
      *=not-true-or-false:*) die "settings.json: ${line##*:} must be true or false, without quotes" ;;
      *) die "settings.json: unexpected value in '${line%%=*}'" ;;
    esac
    printf '%s\n' "$line"
  done
}

# put_settings: the checked settings into ~/.headless/remote/settings.env on
# the machine, for remote/apply-script.sh.
put_settings() {
  local env
  env="$(settings_env)" || exit 1
  printf '%s\n' "$env" | grep -qx "USER_NAME=$LOGIN" || die "settings.json names a user other than LOGIN ($LOGIN) in headless.env"
  printf '%s\n' "$env" | on 'cat > ~/.headless/remote/settings.env'
}

# copy_remote: put the remote step scripts in ~/.headless/remote: the
# shared ones (scripts/remote) and Linux's.
copy_remote() {
  tar_c -C "$SCRIPTS/remote" . -C "$REMOTE_SRC" . | on 'rm -rf ~/.headless/remote && mkdir -p -m 0700 ~/.headless/remote && tar -xf - -C ~/.headless/remote'
}
