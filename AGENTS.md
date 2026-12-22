# Deploying Flarebell, for an AI agent

Goal: Flarebell running on the person's Cloudflare account. `setup.sh` does the work and is safe
to run twice. Read `README.md` for the full picture.

## Rules

- Never commit `settings.json` or `values.json`. They are git-ignored; keep it that way.
- Do not paste account IDs, API tokens or the Access AUD into commits, tickets or chat logs.
- Change the account only through `setup.sh`, apart from step 3. Before each change in step 3, say
  exactly what you will create and wait for the person's yes.
- Never ask for an API token in chat. If you need one, the person sets it in the environment.

## Steps

1. Check `node --version` is 22 or later, `gh auth status` works, and `npx wrangler whoami`
   shows the right account. If not signed in, ask the person to run `npx wrangler login`. If the
   login reaches several accounts, ask which one and export `CLOUDFLARE_ACCOUNT_ID`.
2. Ask the person for: the hostname (a name in a zone on their account, with no DNS record), the
   sender address, their own address, and whether this is a second copy (then choose a `name`).
3. Three things `setup.sh` does not do. If you have a Cloudflare connection that may change these
   settings (such as Cloudflare's MCP server) and the person agrees, do them through the
   Cloudflare API. Otherwise hand them to the person, with the dashboard steps in `README.md`,
   and wait. A `wrangler login` alone can't create the Access application.
   - **Access application.** Read the team domain from
     `GET /accounts/{account_id}/access/organizations` (`auth_domain`). If there is none, the
     person must set up Zero Trust first. Then `POST /accounts/{account_id}/access/apps` with
     `"type": "self_hosted"`, the domain `<hostname>/admin` and one `allow` policy that includes
     only the admins' email addresses. Never protect the whole hostname. The reply's `aud` is
     `accessAud`; write it straight to `settings.json`.
   - **Email sending.** `POST /zones/{zone_id}/email/sending/subdomains` with
     `{"name": "<sender's domain>"}`. This adds DNS records, including a DMARC record that rejects
     unsigned mail if the domain has none. If the domain already sends mail another way, use the
     Flarebell hostname as the sender's domain instead.
   - **Destination addresses.** `POST /accounts/{account_id}/email/routing/addresses` with
     `{"email": "<address>"}` for the operator and everyone who will get alerts.

   Only a person can open the verification email sent to each address and select
   **Verify email address**. Ask them to, and wait.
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
