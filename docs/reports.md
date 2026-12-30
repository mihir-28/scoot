# Feedback from the app

For maintainers. **Help > Send Feedback…** creates an issue without the person needing a GitHub account:

```
Scoot  ──>  relay (Cloudflare Worker)  ──>  issue on GitHub
```

GitHub only takes issues from an account, and a key inside the app could be pulled out and misused. So the key stays in the relay,
[`relay/worker.js`](../relay/worker.js), and belongs to a GitHub App that can touch issues in this one repository and nothing else.

## Set it up once

This is done for `mihir-28/scoot`. It's here for a fork, or for starting again.

1. **Make the GitHub App**, under **Settings > Developer settings > GitHub Apps > New GitHub App** on the account that owns the repository:
   - Name: `scoot-reports`, or anything that's free. Issues appear under this name.
   - Homepage: the repository's address.
   - Webhook: turn **Active** off.
   - Repository permissions: **Issues, Read and write**. Leave everything else alone.
   - Where it can be installed: **Only on this account**.
2. Note the **App ID**, and choose **Generate a private key**. A `.pem` file downloads.
3. Choose **Install App**, then **Only select repositories**, and pick this one.
4. Make the relay, from the `relay` folder, with a free [Cloudflare](https://dash.cloudflare.com/sign-up) account:

   ```sh
   npx wrangler login
   npx wrangler kv namespace create STORE
   npx wrangler deploy
   ```

   Before the last one, put the `id` from the second and the App ID in `wrangler.toml`. Neither is a secret. Wrangler won't run at
   all with an empty `id`, so take that section out until you have one.
5. Give the relay its key, send a test report, then delete the file. `npx wrangler logout` signs the Mac out; the relay stays online:

   ```sh
   npx wrangler secret put PRIVATE_KEY < ~/Downloads/<the key you downloaded>.pem
   ```
6. Put the address it prints, with `/report` at the end, in `app/Resources/Info.plist` under `ReportRelay`.

## Day to day

- **Labels.** Every report gets `from the app`. Problems also get `bug` and what they're about, ideas get `enhancement`.
- **Someone left an email** when the issue ends with "left privately". Look it up by the issue's number, from the `relay` folder:

  ```sh
  npx wrangler kv key get "email:12" --binding STORE --remote
  ```

  Emails are deleted after a year. Don't paste one into the issue.
- **Remove a picture** with `npx wrangler kv key delete "shot:<the name in its link>" --binding STORE --remote`.
- **Limits** are at the top of `worker.js`: 5 reports an hour from one address, 60 a day in all.
- **Test it** with `node --test relay/`. It uses a pretend GitHub and needs no account.
