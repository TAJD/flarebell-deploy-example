#!/usr/bin/env bash
set -euo pipefail

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
  echo "usage: bash setup.sh   (reads settings.json and flarebell.version; safe to run again)"
  exit 0
fi

cd "$(dirname "${BASH_SOURCE[0]}")"
WRANGLER="${WRANGLER:-npx wrangler}"
REPO="TAJD/flarebell"
DEFAULT_NAME="flarebell"

die() {
  echo "ERROR: $*" >&2
  exit 1
}

say() {
  printf '%s\n' "$*"
}

setting() {
  node -e 'const s = JSON.parse(require("fs").readFileSync("settings.json", "utf8")); const v = s[process.argv[1]]; process.stdout.write(typeof v === "string" ? v : "")' "$1"
}

exists_in() {
  printf '%s\n' "$1" | grep -Eiq "(^|[^A-Za-z0-9_.-])$2([^A-Za-z0-9_.-]|\$)"
}

json_find() {
  node -e 'let d = ""; process.stdin.on("data", (c) => (d += c)).on("end", () => { const i = d.indexOf("["); const list = JSON.parse(d.slice(i)); const f = list.find((x) => x[process.argv[1]] === process.argv[2]); process.stdout.write(f ? String(f[process.argv[3]]) : ""); });' "$@"
}

quiet() {
  local label="$1"
  shift
  local out
  out="$("$@" 2>&1)" || {
    printf '%s\n' "$out" >&2
    die "$label failed"
  }
}

[ -f settings.json ] || die "settings.json is missing. Copy settings.example.json to settings.json and fill it in."

PROBLEM="$(node -e '
const fs = require("fs");
let s;
try {
  s = JSON.parse(fs.readFileSync("settings.json", "utf8"));
} catch (e) {
  console.log("settings.json is not valid JSON: " + e.message);
  process.exit(0);
}
if (s === null || typeof s !== "object" || Array.isArray(s)) {
  console.log("settings.json must hold one JSON object");
  process.exit(0);
}
const optional = ["emailFrom", "operatorEmail"];
for (const k of ["hostname", "emailFrom", "operatorEmail", "accessTeamDomain", "accessAud"]) {
  if (typeof s[k] !== "string") {
    console.log("settings.json is missing the text key " + k);
    process.exit(0);
  }
  if (!optional.includes(k) && s[k].trim() === "") {
    console.log("settings.json key " + k + " must not be empty");
    process.exit(0);
  }
}
if ("name" in s && s.name !== "" && (typeof s.name !== "string" || !/^[a-z][a-z0-9-]{0,39}$/.test(s.name) || s.name.endsWith("-"))) {
  console.log("settings.json key name must be 1 to 40 lowercase letters, digits and hyphens, starting with a letter and not ending with a hyphen");
}
')"
[ -z "$PROBLEM" ] || die "$PROBLEM"

HOSTNAME_VALUE="$(setting hostname)"
EMAIL_FROM="$(setting emailFrom)"
OPERATOR_EMAIL="$(setting operatorEmail)"
ACCESS_TEAM_DOMAIN="$(setting accessTeamDomain)"
ACCESS_AUD="$(setting accessAud)"
NAME="$(setting name)"
NAME="${NAME:-$DEFAULT_NAME}"

if [ -f settings.example.json ]; then
  EXAMPLE_HOSTNAME="$(node -e 'process.stdout.write(JSON.parse(require("fs").readFileSync("settings.example.json", "utf8")).hostname ?? "")')"
  [ "$HOSTNAME_VALUE" != "$EXAMPLE_HOSTNAME" ] || die "hostname in settings.json is still the example value $EXAMPLE_HOSTNAME. Set your own hostname."
fi

if [ "$WRANGLER" = "npx wrangler" ] && [ ! -d node_modules/wrangler ]; then
  die "wrangler is not installed. Run npm install first."
fi

VERSION="$(tr -d '[:space:]' < flarebell.version 2>/dev/null || true)"
[ -n "$VERSION" ] || die "flarebell.version is missing or empty. Put a release tag such as v0.3.0 in it."

ASSET="flarebell-$VERSION.tar.gz"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say "Downloading Flarebell $VERSION from $REPO"
gh release download "$VERSION" -R "$REPO" -p "$ASSET" -p "$ASSET.sha256" -D "$TMP" ||
  die "could not download $ASSET and $ASSET.sha256 from release $VERSION of $REPO"

HASH_RESULT="$(node -e '
const fs = require("fs");
const crypto = require("crypto");
const [file, sumFile] = process.argv.slice(1);
const expected = fs.readFileSync(sumFile, "utf8").trim().split(/\s+/)[0].toLowerCase();
const actual = crypto.createHash("sha256").update(fs.readFileSync(file)).digest("hex");
console.log(actual === expected ? "ok" : "expected " + expected + " but got " + actual);
' "$TMP/$ASSET" "$TMP/$ASSET.sha256")"
[ "$HASH_RESULT" = "ok" ] || die "the hash of $ASSET does not match its .sha256 file ($HASH_RESULT). Nothing has been changed in Cloudflare."

rm -rf vendor
mkdir vendor
tar -xzf "$TMP/$ASSET" --strip-components=1 -C vendor
say "Unpacked into vendor/"

if [ -n "${CLOUDFLARE_ACCOUNT_ID:-}" ]; then
  ACCOUNT_ID="$CLOUDFLARE_ACCOUNT_ID"
else
  WHOAMI="$($WRANGLER whoami --json)" || die "wrangler is not signed in. Run: npx wrangler login (or set CLOUDFLARE_API_TOKEN)"
  ACCOUNTS="$(printf '%s' "$WHOAMI" | node -e 'let d = ""; process.stdin.on("data", (c) => (d += c)).on("end", () => { const w = JSON.parse(d.slice(d.indexOf("{"))); process.stdout.write((w.accounts ?? []).map((a) => a.id).join(" ")); });')"
  case "$ACCOUNTS" in
    "") die "wrangler whoami lists no Cloudflare account. Sign in with an account that can deploy Workers." ;;
    *" "*) die "this login can reach more than one Cloudflare account. Set CLOUDFLARE_ACCOUNT_ID to the one to use, then run setup again." ;;
  esac
  ACCOUNT_ID="$ACCOUNTS"
fi
export CLOUDFLARE_ACCOUNT_ID="$ACCOUNT_ID"

if [ "$NAME" = "$DEFAULT_NAME" ]; then
  PREFIX=""
else
  PREFIX="$NAME-"
fi
BUCKET="$NAME-samples"

DB_ID="$($WRANGLER d1 list --json | json_find name "$NAME" uuid)"
if [ -n "$DB_ID" ]; then
  say "D1 database $NAME: exists"
else
  quiet "creating D1 database $NAME" $WRANGLER d1 create "$NAME"
  say "D1 database $NAME: created"
  DB_ID="$($WRANGLER d1 list --json | json_find name "$NAME" uuid)"
fi
[ -n "$DB_ID" ] || die "could not read the ID of D1 database $NAME"

KV_ID="$($WRANGLER kv namespace list | json_find title "$NAME-kv" id)"
if [ -n "$KV_ID" ]; then
  say "KV namespace $NAME-kv: exists"
else
  quiet "creating KV namespace $NAME-kv" $WRANGLER kv namespace create "$NAME-kv"
  say "KV namespace $NAME-kv: created"
  KV_ID="$($WRANGLER kv namespace list | json_find title "$NAME-kv" id)"
fi
[ -n "$KV_ID" ] || die "could not read the ID of KV namespace $NAME-kv"

BUCKETS="$($WRANGLER r2 bucket list)"
if exists_in "$BUCKETS" "$BUCKET"; then
  say "R2 bucket $BUCKET: exists"
else
  quiet "creating R2 bucket $BUCKET" $WRANGLER r2 bucket create "$BUCKET"
  say "R2 bucket $BUCKET: created"
fi

RULES="$($WRANGLER r2 bucket lifecycle list "$BUCKET")"
if exists_in "$RULES" "expire-samples"; then
  say "R2 rule expire-samples: exists"
else
  quiet "adding the expire-samples rule" $WRANGLER r2 bucket lifecycle add "$BUCKET" expire-samples --expire-days 30 --force
  say "R2 rule expire-samples: created"
fi

QUEUES="$($WRANGLER queues list)"
for queue in "${PREFIX}error-events" "${PREFIX}error-events-dlq" "${PREFIX}notifications" "${PREFIX}notifications-dlq"; do
  if exists_in "$QUEUES" "$queue"; then
    say "Queue $queue: exists"
  else
    quiet "creating queue $queue" $WRANGLER queues create "$queue"
    say "Queue $queue: created"
  fi
done

node -e '
const fs = require("fs");
const s = JSON.parse(fs.readFileSync("settings.json", "utf8"));
const [accountId, databaseId, kvId, name] = process.argv.slice(1);
const values = {
  accountId,
  hostname: s.hostname,
  databaseId,
  kvId,
  emailFrom: s.emailFrom,
  operatorEmail: s.operatorEmail,
  accessTeamDomain: s.accessTeamDomain,
  accessAud: s.accessAud,
};
if (name !== "flarebell") values.name = name;
fs.writeFileSync("values.json", JSON.stringify(values, null, 2) + "\n");
' "$ACCOUNT_ID" "$DB_ID" "$KV_ID" "$NAME"
node vendor/configure.mjs values.json

$WRANGLER d1 migrations apply "$NAME" --remote --config vendor/wrangler.json
$WRANGLER deploy --config vendor/wrangler.json

SECRETS="$($WRANGLER secret list --config vendor/wrangler.json)"
if exists_in "$SECRETS" "TOKEN_SIGNING_KEY"; then
  say "Secret TOKEN_SIGNING_KEY: exists"
else
  node -e 'process.stdout.write(require("crypto").generateKeyPairSync("ed25519").privateKey.export({ type: "pkcs8", format: "pem" }))' |
    $WRANGLER secret put TOKEN_SIGNING_KEY --config vendor/wrangler.json
  say "Secret TOKEN_SIGNING_KEY: created"
fi

LIVE_FAILED=0
if [ -n "${CLOUDFLARE_API_TOKEN:-}" ]; then
  node vendor/check-live.mjs || LIVE_FAILED=1
else
  say "Live check skipped: set CLOUDFLARE_API_TOKEN to a token that can read Workers scripts to compare the live schedule and queues with the config."
fi

say ""
say "Checks for the steps you do by hand:"

if [ -n "$EMAIL_FROM" ]; then
  EMAIL_DOMAIN="${EMAIL_FROM#*@}"
else
  EMAIL_DOMAIN="$HOSTNAME_VALUE"
  say "Sender: emailFrom is empty, so alerts come from alerts@$HOSTNAME_VALUE."
fi
if ! SENDING="$($WRANGLER email sending list "$EMAIL_DOMAIN" 2>&1)"; then
  say "Email sending: could not check, because this sign-in can't read email settings. In the dashboard, check that Compute > Email Service > Email Sending lists $EMAIL_DOMAIN. Without it Flarebell can't email, and it isn't good at alerting without email."
elif exists_in "$SENDING" "$EMAIL_DOMAIN"; then
  say "Email sending: OK for $EMAIL_DOMAIN"
else
  say "Email sending: not found for $EMAIL_DOMAIN. In the dashboard go to Compute > Email Service > Email Sending > Onboard Domain and add $EMAIL_DOMAIN, or run: npx wrangler email sending enable $EMAIL_DOMAIN"
fi

if [ -z "$OPERATOR_EMAIL" ]; then
  say "Operator address: operatorEmail is empty, so nobody hears when Flarebell itself fails. Put an address in operatorEmail and run setup again."
elif ! ADDRESSES="$($WRANGLER email routing addresses list 2>&1)"; then
  say "Operator address: could not check, because this sign-in can't read email settings. In the dashboard, check that Email Routing > Destination Addresses shows $OPERATOR_EMAIL as verified."
else
  OPERATOR_LOWER="$(printf '%s' "$OPERATOR_EMAIL" | tr '[:upper:]' '[:lower:]')"
  OPERATOR_LINE="$(printf '%s\n' "$ADDRESSES" | tr '[:upper:]' '[:lower:]' | grep -F -- "$OPERATOR_LOWER" | head -n 1 || true)"
  if [ -z "$OPERATOR_LINE" ]; then
    say "Operator address: $OPERATOR_EMAIL is not a destination address. In the dashboard go to Email Service > Email Routing > Destination Addresses and add it, or run: npx wrangler email routing addresses create $OPERATOR_EMAIL. Then open the verification email."
  elif printf '%s' "$OPERATOR_LINE" | grep -Eiq 'pending|unverified|not verified'; then
    say "Operator address: $OPERATOR_EMAIL is waiting for verification. Open the email Cloudflare sent to it and select Verify email address."
  else
    say "Operator address: OK, $OPERATOR_EMAIL is a verified destination address"
  fi
fi

EXAMPLE_TEAM=""
EXAMPLE_AUD=""
if [ -f settings.example.json ]; then
  EXAMPLE_TEAM="$(node -e 'process.stdout.write(JSON.parse(require("fs").readFileSync("settings.example.json", "utf8")).accessTeamDomain ?? "")')"
  EXAMPLE_AUD="$(node -e 'process.stdout.write(JSON.parse(require("fs").readFileSync("settings.example.json", "utf8")).accessAud ?? "")')"
fi
if [ "$ACCESS_TEAM_DOMAIN" = "$EXAMPLE_TEAM" ] || [ "$ACCESS_AUD" = "$EXAMPLE_AUD" ]; then
  say "Access: accessTeamDomain or accessAud is still an example value. Create the Access application for https://$HOSTNAME_VALUE (path admin), copy its team domain and AUD tag into settings.json and run setup again. Until then /admin answers 503."
else
  say "Access: OK, settings are filled in for $ACCESS_TEAM_DOMAIN (setup cannot check the application itself)"
fi

say ""
say "Dashboard: https://$HOSTNAME_VALUE/admin"
say "Next: connect an app, https://tajd.github.io/flarebell/connect/"

[ "$LIVE_FAILED" = 0 ] || die "the live check found differences (see above)"
