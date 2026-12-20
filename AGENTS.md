# Deploying Flarebell, for an AI agent

Goal: Flarebell running on the person's Cloudflare account. `setup.sh` does the work and is safe
to run twice. Read `README.md` for the full picture.

## Rules

- Never commit `settings.json` or `values.json`. They are git-ignored; keep it that way.
- Do not paste account IDs, API tokens or the Access AUD into commits, tickets or chat logs.
- Do not run any command that changes the account except through `setup.sh`.

## Steps

1. Check `node --version` is 22 or later, `gh auth status` works, and `npx wrangler whoami`
   shows the right account. If not signed in, ask the person to run `npx wrangler login`. If the
   login reaches several accounts, ask which one and export `CLOUDFLARE_ACCOUNT_ID`.
2. Ask the person for: the hostname (a name in a zone on their account, with no DNS record), the
   sender address, their own address, and whether this is a second copy (then choose a `name`).
3. Hand these to the person, because Cloudflare does not let a script do them, and wait for
   them to finish:
   - Create the Access application for the hostname with path `admin`, with an Allow policy for
     the admins. They give you its team domain and AUD tag.
   - Open the verification email for each destination address and select Verify email address.
   - Onboard the sender's domain under Email Service > Email Sending (or run
     `npx wrangler email sending enable <domain>` if they agree).
4. `cp settings.example.json settings.json`, then fill it in with the values above.
5. `npm install`, then `npm run setup`. Read the output.
6. The last section lists the manual steps as `OK` or what is missing and how to fix it. Pass
   each missing item to the person, then run `npm run setup` again until all are `OK`.
7. Tell the person the dashboard address, `https://<hostname>/admin`, and point them to
   https://tajd.github.io/flarebell/connect/ to connect an app.

## Upgrade

Edit the tag in `flarebell.version`, then run `npm run setup`.

## Failures

- A hash mismatch means the download is not trusted. Stop and tell the person; do not work
  around it.
- Run `npm test` after editing `setup.sh`.
