# Deploying Flarebell, for an AI agent

Goal: Flarebell running on the person's Cloudflare account. `setup.sh` does the work and is safe
to run twice. Read `README.md` for the full picture.

## Rules

- Never commit `settings.json` or `values.json`. They are git-ignored; keep it that way.
- Keep account IDs and the Access AUD out of commits and tickets. Keep API tokens out of commits,
  tickets and chat.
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
   The exception is `Email sending:` or `Operator address:` followed by `could not check, because
   this sign-in can't read email settings`. A `wrangler login` can't read them, so don't run setup
   again for that line. If you have a Cloudflare connection, check both through it: the sender's
   domain is in `GET /zones/{zone_id}/email/sending/subdomains`, and the operator address is
   verified in `GET /accounts/{account_id}/email/routing/addresses`. Otherwise ask the person to
   check in the dashboard, where the line says.
7. Tell the person the dashboard address, `https://<hostname>/admin`.
8. Check that alerts arrive. This needs the person's sign-in and mailbox, so ask them to do the
   following, and wait:
   - Sign in at `https://<hostname>/admin`.
   - Connect an app, with their own address on the team:
     https://tajd.github.io/flarebell/connect/
   - Open the email and press **Confirm my address**.
   - Press **Send a test email** on the app's page.

   The install is finished when that email arrives.

## Upgrade

Edit the tag in `flarebell.version`, then run `npm run setup`.

## Failures

- A hash mismatch means the download is not trusted. Stop and tell the person; do not work
  around it.
- Run `npm test` after editing `setup.sh`.
