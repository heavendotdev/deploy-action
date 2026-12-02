# Deploy to Heaven

A GitHub Action that deploys the commit your tests passed to a [Heaven](https://heaven.dev) Computer, waits until it's live, and fails the job if it isn't.

```yaml
- uses: heavendotdev/deploy-action@v1
  with:
    ssh-key: ${{ secrets.HEAVEN_SSH_KEY }}
    computer: my-app
```

The step pushes the commit over SSH with a key that can only push to that one Computer. The Computer builds the commit, checks that it answers, and only then puts it live. The version already live keeps serving if the new one fails. The full guide is at [heaven.dev/docs/github-actions](https://heaven.dev/docs/github-actions).

## Set up

1. Add a `Procfile` to your repository whose `web:` line starts your app on `$PORT`. See [Deploy with git push](https://heaven.dev/docs/deploys).
2. Make a key that can only push to your Computer, and store it in a GitHub environment:

   ```sh
   ssh-keygen -t ed25519 -N '' -C github -f deploy
   ssh cli@heaven.dev ssh-key add --computer my-app --git-only --label github "$(cat deploy.pub)"
   gh secret set HEAVEN_SSH_KEY --env production < deploy
   rm deploy deploy.pub
   ```

   The key opens no shell and reaches no other Computer. What it pushes still runs on your Computer, so keep it as secret as any deploy key.

3. Add this workflow. It tests each push to `main`, then deploys the commit it tested:

   ```yaml
   # .github/workflows/deploy.yml
   name: Test and deploy
   on:
     push:
       branches: [main]
   permissions:
     contents: read
   jobs:
     test:
       runs-on: ubuntu-latest
       steps:
         - uses: actions/checkout@v7
         - run: make test
     deploy:
       needs: test
       runs-on: ubuntu-latest
       environment:
         name: production
         url: ${{ steps.heaven.outputs.url }}
       concurrency:
         group: production
         cancel-in-progress: false
       steps:
         - uses: actions/checkout@v7
           with:
             fetch-depth: 0
             persist-credentials: false
         - id: heaven
           uses: heavendotdev/deploy-action@v1
           with:
             ssh-key: ${{ secrets.HEAVEN_SSH_KEY }}
             computer: my-app
   ```

   `fetch-depth: 0` is needed: Heaven refuses a push from a shallow clone.

## Inputs

| Input | Default | What it is |
|---|---|---|
| `ssh-key` | required | The private half of a git-only key for the Computer. |
| `computer` | required | The Computer to deploy to. |
| `sha` | `github.sha` | The commit to deploy, the one your tests passed. |
| `path` | `app` | The repository on the Computer that the push deploys. |
| `branch` | `main` | The branch of that repository that runs. |
| `force` | `false` | Push even when the commit doesn't follow the one on the Computer, as after a rewritten history. |
| `timeout` | `1200` | Seconds to wait for the deploy to end. |
| `host` | `heaven.dev` | Heaven's address. |
| `known-hosts` | heaven.dev's key | The `known_hosts` line that pins the host's SSH key. Only needed for another host. |

## Outputs

| Output | What it is |
|---|---|
| `state` | How the deploy ended: `live`, `failed`, `replaced`, `held`, `superseded`, `interrupted`, or `unavailable` on a Computer started before deploys existed. |
| `sha` | The commit deployed. |
| `url` | The website's address, set only when the commit is live and the website is public. |

## Requirements

The step runs `bash`, `git`, `ssh` and `python3`, which GitHub's own runners have. On a self-hosted runner, install them first. It connects only to heaven.dev's own SSH host key, which it carries, and never prompts.

A Computer started before deploys existed needs a restart first; the step says so if it does.

## License

[MIT](LICENSE)
