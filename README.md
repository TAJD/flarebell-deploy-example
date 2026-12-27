# Flarebell deploy example

One script that puts [Flarebell](https://github.com/TAJD/flarebell) on your own Cloudflare account. It
downloads a numbered release, creates the Cloudflare resources it needs, applies the database
migrations and deploys. You can run it again at any time: it creates only what is missing.

## Install it with a coding agent

Paste this into your coding agent. You sign in to Cloudflare and open its verification emails.

```text
Deploy Flarebell to my Cloudflare account. Clone https://github.com/TAJD/flarebell-deploy-example and follow its AGENTS.md. Before you change anything in my account outside its setup script, tell me what and wait for my yes.
```

To run it yourself, follow the rest of this page.

## What you need

- A domain on Cloudflare, using Cloudflare DNS. Flarebell gets its own hostname in it, such as
  `flarebell.example.com`.
- R2 turned on for the account (dashboard: Storage & databases > R2).
- Node 22 or later, and the [GitHub CLI](https://cli.github.com/) (`gh`), signed in.
- A Cloudflare login: run `npx wrangler login`, or set `CLOUDFLARE_API_TOKEN`.

## Three steps the script doesn't do

Do these first, in the Cloudflare dashboard. If your login can read email settings, the script
checks the last two and tells you what is missing.

1. **Create the Access application.** In Zero Trust, go to Access controls > Applications >
   Create new application > Self-hosted and private. Add your hostname with the path `admin`, and
   an Allow policy for the people who may use the dashboard. Do not protect the whole host: the
   page under `/verify/` must stay public. Then reopen the application and copy its
   **Application Audience (AUD) Tag**. Your team domain is `<team-name>.cloudflareaccess.com`; the
   team name is under Zero Trust > Settings.
2. **Verify the addresses that will get alerts.** Under Email Service > Email Routing >
   Destination Addresses, add your own address and every address that will get alerts. Each owner
   must open the email from Cloudflare and select **Verify email address**. On the Workers Free
   plan, Cloudflare delivers only to verified addresses.
3. **Turn on email sending for your domain.** Under Compute > Email Service > Email Sending,
   select Onboard Domain and choose the domain of your sender address. Wait a few minutes for the
   DNS records to appear.

Flarebell runs without email, but it is not good at alerting without it.

## Run it

```bash
cp settings.example.json settings.json
```

Edit `settings.json`:

| Key | Value |
| --- | --- |
| `hostname` | The hostname Flarebell will use. Must not already have a DNS record. |
| `emailFrom` | The sender address. Its domain must have email sending turned on. Leave it empty to send from `alerts@` your hostname. |
| `operatorEmail` | Your address. Receives mail when Flarebell itself fails. Must be verified. |
| `accessTeamDomain` | `<team-name>.cloudflareaccess.com`, without `https://`. |
| `accessAud` | The AUD tag from step 1. |
| `name` | Optional. Leave it as `flarebell`, or use another name for a second copy in the same account. |

Then:

```bash
npm install
npm run setup
```

If your login can reach more than one Cloudflare account, set `CLOUDFLARE_ACCOUNT_ID` first. To
also compare the live schedule and queues with the config, set `CLOUDFLARE_API_TOKEN` to a token
with the account permission Workers Scripts Read.

When it finishes, open `https://<hostname>/admin`, then
[connect an app](https://tajd.github.io/flarebell/connect/).

`settings.json` and `values.json` hold your own details. They are git-ignored; do not commit them.

## Upgrade

Change the tag in `flarebell.version` (for example to `v0.4.0`) and run `npm run setup` again.
Migrations are applied before the new version is deployed.

## Remove it

First empty the R2 bucket, which can't be deleted while it holds samples: in the dashboard, go to
R2 object storage, choose the bucket, then Settings > Empty Bucket. The bucket is
`flarebell-samples`, or `<name>-samples` for a copy with its own `name`.

For the default copy:

```bash
npx wrangler queues consumer remove error-events flarebell
npx wrangler queues consumer remove notifications flarebell
npx wrangler delete flarebell
npx wrangler d1 delete flarebell
npx wrangler kv namespace delete --namespace-id <kv id from values.json>
npx wrangler r2 bucket delete flarebell-samples
npx wrangler queues delete error-events
npx wrangler queues delete error-events-dlq
npx wrangler queues delete notifications
npx wrangler queues delete notifications-dlq
```

For a copy named `flarebell-test` (put your own `name` in its place):

```bash
npx wrangler queues consumer remove flarebell-test-error-events flarebell-test
npx wrangler queues consumer remove flarebell-test-notifications flarebell-test
npx wrangler delete flarebell-test
npx wrangler d1 delete flarebell-test
npx wrangler kv namespace delete --namespace-id <kv id from values.json>
npx wrangler r2 bucket delete flarebell-test-samples
npx wrangler queues delete flarebell-test-error-events
npx wrangler queues delete flarebell-test-error-events-dlq
npx wrangler queues delete flarebell-test-notifications
npx wrangler queues delete flarebell-test-notifications-dlq
```

Then delete the Access application and the destination addresses in the dashboard if you no
longer need them.

## Tests

`npm test` runs `setup.test.sh`, which checks the script against fake `wrangler` and `gh`
commands. It does not touch a Cloudflare account.

## Licence

Apache-2.0.
