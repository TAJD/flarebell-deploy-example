#!/usr/bin/env bash
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETUP_SRC="${SETUP_SRC:-$HERE/setup.sh}"
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

unset CLOUDFLARE_API_TOKEN CLOUDFLARE_ACCOUNT_ID
export WRANGLER=wrangler
export FAKE_ACCOUNTS='[{"name":"Example","id":"0123456789abcdef0123456789abcdef"}]'
export FAKE_SENDING_DOMAINS="flarebell.test.example.com"
export FAKE_ADDRESSES="you@example.com"

wrangler() {
  printf 'wrangler %s\n' "$*" >> "$FAKE_STATE/calls.log"
  local cfg="" prev="" arg
  for arg in "$@"; do
    [ "$prev" = "--config" ] && cfg="$arg"
    prev="$arg"
  done
  case "$1 ${2:-}" in
    "whoami --json")
      printf '{"loggedIn":true,"authType":"OAuth Token","email":"user@example.com","accounts":%s}\n' "$FAKE_ACCOUNTS"
      ;;
    "d1 list")
      awk -F'\t' 'BEGIN { printf "[" } { printf "%s{\"uuid\":\"%s\",\"name\":\"%s\"}", (NR > 1 ? "," : ""), $2, $1 } END { print "]" }' "$FAKE_STATE/d1.txt"
      ;;
    "d1 create")
      printf '%s\tuuid-%s\n' "$3" "$3" >> "$FAKE_STATE/d1.txt"
      echo "Successfully created DB '$3'"
      ;;
    "d1 migrations")
      [ -f "$cfg" ] || { echo "no config at $cfg" >&2; return 1; }
      echo "Migrations applied"
      ;;
    "kv namespace")
      case "$3" in
        list)
          awk -F'\t' 'BEGIN { printf "[" } { printf "%s{\"id\":\"%s\",\"title\":\"%s\"}", (NR > 1 ? "," : ""), $2, $1 } END { print "]" }' "$FAKE_STATE/kv.txt"
          ;;
        create)
          printf '%s\tkvid-%s\n' "$4" "$4" >> "$FAKE_STATE/kv.txt"
          echo "Created namespace $4"
          ;;
      esac
      ;;
    "r2 bucket")
      case "$3" in
        list)
          while read -r b; do
            [ -n "$b" ] && printf 'name:           %s\ncreation_date:  2026-12-20T00:00:00.000Z\n\n' "$b"
          done < "$FAKE_STATE/r2.txt"
          ;;
        create) echo "$4" >> "$FAKE_STATE/r2.txt" ;;
        lifecycle)
          case "$4" in
            list)
              if grep -qx "$5" "$FAKE_STATE/rules.txt"; then
                printf 'name:        expire-samples\nprefix:      (all prefixes)\nconditions:  Expire objects after 30 days\n'
              else
                echo "There are no lifecycle rules for bucket '$5'."
              fi
              ;;
            add) echo "$5" >> "$FAKE_STATE/rules.txt" ;;
          esac
          ;;
      esac
      ;;
    "queues list")
      echo "┌──────────────────────────────────┬──────────────────────┬──────────────────────────┐"
      while read -r q; do
        [ -n "$q" ] && printf '│ %s │ %s │ 2026-12-20T00:00:00Z │\n' "id-$q" "$q"
      done < "$FAKE_STATE/queues.txt"
      echo "└──────────────────────────────────┴──────────────────────┴──────────────────────────┘"
      ;;
    "queues create") echo "$3" >> "$FAKE_STATE/queues.txt" ;;
    deploy*)
      [ -f "$cfg" ] || { echo "no config at $cfg" >&2; return 1; }
      touch "$FAKE_STATE/worker"
      ;;
    "secret list")
      [ -f "$FAKE_STATE/worker" ] || { echo "This Worker does not exist" >&2; return 1; }
      printf '[\n'
      awk 'BEGIN { first = 1 } { printf "%s  {\"name\": \"%s\", \"type\": \"secret_text\"}\n", (first ? "" : ",\n"), $1; first = 0 } END { }' "$FAKE_STATE/secrets.txt"
      printf ']\n'
      ;;
    "secret put")
      cat > /dev/null
      [ -f "$FAKE_STATE/worker" ] || { echo "This Worker does not exist" >&2; return 1; }
      echo "$3" >> "$FAKE_STATE/secrets.txt"
      ;;
    "email sending")
      [ -z "${FAKE_EMAIL_AUTH_ERROR:-}" ] || { echo "Authentication error [code: 10000]" >&2; return 1; }
      printf '%s\n' "$FAKE_SENDING_DOMAINS" | tr ',' '\n' | while read -r d; do
        [ -n "$d" ] && printf 'subdomain: %s   status: enabled\n' "$d"
      done
      ;;
    "email routing")
      [ -z "${FAKE_EMAIL_AUTH_ERROR:-}" ] || { echo "Authentication error [code: 10000]" >&2; return 1; }
      printf '%s\n' "$FAKE_ADDRESSES" | tr ',' '\n' | while read -r a; do
        [ -n "$a" ] && printf '%s   verified: 2026-12-20T00:00:00Z\n' "$a"
      done
      ;;
    *)
      echo "fake wrangler: unexpected call: $*" >&2
      return 1
      ;;
  esac
}

gh() {
  printf 'gh %s\n' "$*" >> "$FAKE_STATE/calls.log"
  local dest="" prev="" arg
  for arg in "$@"; do
    [ "$prev" = "-D" ] && dest="$arg"
    prev="$arg"
  done
  cp "$FAKE_RELEASE"/* "$dest"/
}

export -f wrangler gh

build_release() {
  local dir="$1" sumhash="${2:-}"
  local pkg
  pkg="$ROOT/pkg-$(basename "$dir")/flarebell-v0.3.0"
  mkdir -p "$pkg" "$dir"
  cat > "$pkg/configure.mjs" <<'EOF'
import { readFileSync, writeFileSync } from "node:fs";
const v = JSON.parse(readFileSync(process.argv[2], "utf8"));
const config = { name: v.name ?? "flarebell", account_id: v.accountId, database_id: v.databaseId, kv_id: v.kvId };
writeFileSync(new URL("wrangler.json", import.meta.url), JSON.stringify(config));
console.log("Wrote wrangler.json");
EOF
  cat > "$pkg/check-live.mjs" <<'EOF'
console.log("check-live: live matches wrangler.json");
EOF
  tar -czf "$dir/flarebell-v0.3.0.tar.gz" -C "$(dirname "$pkg")" flarebell-v0.3.0
  local hash
  hash="${sumhash:-$(node -e 'process.stdout.write(require("crypto").createHash("sha256").update(require("fs").readFileSync(process.argv[1])).digest("hex"))' "$dir/flarebell-v0.3.0.tar.gz")}"
  printf '%s  flarebell-v0.3.0.tar.gz\n' "$hash" > "$dir/flarebell-v0.3.0.tar.gz.sha256"
}

build_release "$ROOT/release-good"
build_release "$ROOT/release-bad" "0000000000000000000000000000000000000000000000000000000000000000"

default_settings() {
  cat <<'EOF'
{
  "hostname": "flarebell.test.example.com",
  "emailFrom": "alerts@flarebell.test.example.com",
  "operatorEmail": "you@example.com",
  "accessTeamDomain": "acme.cloudflareaccess.com",
  "accessAud": "abc123",
  "name": "flarebell"
}
EOF
}

fails=0
CASE=""

fail() {
  echo "FAIL [$CASE]: $*"
  fails=$((fails + 1))
}

new_case() {
  CASE="$1"
  D="$ROOT/case-$1"
  mkdir -p "$D/.state"
  : > "$D/.state/calls.log"
  for f in d1 kv r2 rules queues secrets; do : > "$D/.state/$f.txt"; done
  cp "$SETUP_SRC" "$D/setup.sh"
  cp "$HERE/flarebell.version" "$HERE/settings.example.json" "$D/"
  default_settings > "$D/settings.json"
  export FAKE_STATE="$D/.state"
  export FAKE_RELEASE="$ROOT/release-good"
}

run_setup() {
  RC=0
  (cd "$D" && bash setup.sh) > "$D/out.txt" 2>&1 || RC=$?
  OUT="$(cat "$D/out.txt")"
}

calls() {
  cat "$FAKE_STATE/calls.log"
}

expect_rc() {
  [ "$RC" = "$1" ] || fail "expected exit $1, got $RC. Output: $(tail -n 8 "$D/out.txt" | tr '\n' '|')"
}

expect_calls() {
  local got
  got="$(grep -Fxc -- "$1" "$FAKE_STATE/calls.log" || true)"
  [ "$got" = "$2" ] || fail "expected $2 call(s) of '$1', saw $got. Calls: $(calls | tr '\n' '|')"
}

expect_calls_matching() {
  local got
  got="$(grep -Ec -- "$1" "$FAKE_STATE/calls.log" || true)"
  [ "$got" = "$2" ] || fail "expected $2 call(s) matching '$1', saw $got. Calls: $(calls | tr '\n' '|')"
}

expect_out() {
  printf '%s\n' "$OUT" | grep -Fq -- "$1" || fail "expected output to contain '$1'. Output: $(tail -n 8 "$D/out.txt" | tr '\n' '|')"
}

expect_no_out() {
  if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then
    fail "expected output not to contain '$1'. Output: $(tail -n 8 "$D/out.txt" | tr '\n' '|')"
  fi
}

expect_no_wrangler() {
  local got
  got="$(grep -c '^wrangler ' "$FAKE_STATE/calls.log" || true)"
  [ "$got" = "0" ] || fail "expected no wrangler call, saw $got. Calls: $(calls | tr '\n' '|')"
}

new_case first-run
export CLOUDFLARE_API_TOKEN=test-token
run_setup
unset CLOUDFLARE_API_TOKEN
expect_rc 0
expect_calls "wrangler d1 create flarebell" 1
expect_calls "wrangler kv namespace create flarebell-kv" 1
expect_calls "wrangler r2 bucket create flarebell-samples" 1
expect_calls "wrangler r2 bucket lifecycle add flarebell-samples expire-samples --expire-days 30 --force" 1
expect_calls_matching '^wrangler queues create ' 4
expect_calls "wrangler queues create error-events" 1
expect_calls "wrangler queues create error-events-dlq" 1
expect_calls "wrangler queues create notifications" 1
expect_calls "wrangler queues create notifications-dlq" 1
expect_calls "wrangler d1 migrations apply flarebell --remote --config vendor/wrangler.json" 1
expect_calls "wrangler deploy --config vendor/wrangler.json" 1
expect_calls "wrangler secret put TOKEN_SIGNING_KEY --config vendor/wrangler.json" 1
deploy_line="$(grep -n '^wrangler deploy' "$FAKE_STATE/calls.log" | head -n 1 | cut -d: -f1)"
put_line="$(grep -n '^wrangler secret put' "$FAKE_STATE/calls.log" | head -n 1 | cut -d: -f1)"
{ [ -n "$deploy_line" ] && [ -n "$put_line" ] && [ "$deploy_line" -lt "$put_line" ]; } || fail "the secret must be put after the first deploy (deploy line '$deploy_line', put line '$put_line')"
[ -f "$D/values.json" ] && grep -q '"databaseId": "uuid-flarebell"' "$D/values.json" || fail "values.json missing or without the D1 ID"
grep -q '"name"' "$D/values.json" && fail "values.json must not carry name for the default name"
expect_out "D1 database flarebell: created"
expect_out "check-live: live matches"
expect_out "Email sending: OK"
expect_out "Operator address: OK"
expect_out "Dashboard: https://flarebell.test.example.com/admin"

CASE=second-run
: > "$FAKE_STATE/calls.log"
run_setup
expect_rc 0
expect_calls_matching ' create | add |secret put' 0
expect_calls "wrangler deploy --config vendor/wrangler.json" 1
expect_calls "wrangler d1 migrations apply flarebell --remote --config vendor/wrangler.json" 1
expect_out "D1 database flarebell: exists"
expect_no_out ": created"
expect_out "Live check skipped"

new_case custom-name
(cd "$D" && node -e 'const fs = require("fs"); const s = JSON.parse(fs.readFileSync("settings.json", "utf8")); s.name = "fb-test"; fs.writeFileSync("settings.json", JSON.stringify(s));')
run_setup
expect_rc 0
expect_calls "wrangler d1 create fb-test" 1
expect_calls "wrangler kv namespace create fb-test-kv" 1
expect_calls "wrangler r2 bucket create fb-test-samples" 1
expect_calls "wrangler r2 bucket lifecycle add fb-test-samples expire-samples --expire-days 30 --force" 1
expect_calls "wrangler queues create fb-test-error-events" 1
expect_calls "wrangler queues create fb-test-error-events-dlq" 1
expect_calls "wrangler queues create fb-test-notifications" 1
expect_calls "wrangler queues create fb-test-notifications-dlq" 1
expect_calls "wrangler d1 migrations apply fb-test --remote --config vendor/wrangler.json" 1
expect_calls_matching '^wrangler (d1 create|kv namespace create|r2 bucket create|queues create) (flarebell|error-events|notifications)' 0
grep -q '"name": "fb-test"' "$D/values.json" || fail "values.json lacks name fb-test"

new_case no-settings
rm "$D/settings.json"
run_setup
expect_rc 1
expect_out "settings.json is missing"
expect_no_wrangler

new_case not-json
echo "{ nope" > "$D/settings.json"
run_setup
expect_rc 1
expect_out "not valid JSON"
expect_no_wrangler

new_case missing-key
(cd "$D" && node -e 'const fs = require("fs"); const s = JSON.parse(fs.readFileSync("settings.json", "utf8")); delete s.accessAud; fs.writeFileSync("settings.json", JSON.stringify(s));')
run_setup
expect_rc 1
expect_out "missing the text key accessAud"
expect_no_wrangler

new_case empty-key
(cd "$D" && node -e 'const fs = require("fs"); const s = JSON.parse(fs.readFileSync("settings.json", "utf8")); s.hostname = ""; fs.writeFileSync("settings.json", JSON.stringify(s));')
run_setup
expect_rc 1
expect_out "hostname must not be empty"
expect_no_wrangler

new_case wrong-hash
export FAKE_RELEASE="$ROOT/release-bad"
run_setup
expect_rc 1
expect_out "does not match"
expect_no_wrangler
[ -d "$D/vendor" ] && fail "vendor/ must not be created when the hash is wrong"

new_case no-email
(cd "$D" && node -e 'const fs = require("fs"); const s = JSON.parse(fs.readFileSync("settings.json", "utf8")); s.emailFrom = ""; fs.writeFileSync("settings.json", JSON.stringify(s));')
run_setup
expect_rc 0
expect_out "alerts come from alerts@flarebell.test.example.com"
expect_calls "wrangler email sending list flarebell.test.example.com" 1
expect_out "Email sending: OK for flarebell.test.example.com"

new_case email-unreadable
export FAKE_EMAIL_AUTH_ERROR=1
run_setup
unset FAKE_EMAIL_AUTH_ERROR
expect_rc 0
expect_out "Email sending: could not check"
expect_out "Operator address: could not check"
if grep -qF "not found for" "$D/out.txt" 2>/dev/null || grep -qF "is not a destination address" "$D/out.txt" 2>/dev/null; then fail "an unreadable email setting must not be reported as missing"; fi

if [ "$fails" -gt 0 ]; then
  echo "$fails check(s) failed"
  exit 1
fi
echo "All setup.sh cases passed"
