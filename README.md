# Deploy to Heaven

> **Legacy action.** Version 1 pushes to a Computer on the previous Heaven service. It requires that service’s SSH deployment protocol. Do not configure it for a new project or supply a project API key as the SSH key.

[Heaven](https://heaven.dev) now provides fast, reliable, and cheap sandboxes for coding agents. A sandbox can build and test a commit and serve a [web preview](https://heaven.dev/docs/previews) while it runs. Closing a shell leaves the sandbox running. A preview expires and is unsuitable as a production deployment target.

## Build and test with GitHub Actions

Before moving a workflow, [estimate its monthly runner cost](https://heaven.dev/use-cases/github-actions) using the number of jobs, their duration and the runner size.

1. Connect your private repository to a funded [Heaven project](https://heaven.dev/projects) with [Heaven Runtime CI](https://github.com/apps/heaven-runtime-ci). A project owner should review the repository and runner settings.
2. Copy the **runs-on** value shown for that repository into the build job of your existing workflow. Keep your checkout, build and test steps. Remove the v1 deploy step from the new workflow.
3. Upload the [artifacts](https://heaven.dev/docs/files#runners) you want to keep before the job ends. Each job gets a fresh runner and its local disk is discarded.
4. Send any production release to a separately configured deployment target. Verify the release before retiring the old workflow.

For pull request reviews, [share a private preview](https://heaven.dev/use-cases/app-previews) from a separate sandbox so the link stays available after the runner exits. See [usage pricing](https://heaven.dev/docs/spending) and the [sandbox quickstart](https://heaven.dev/docs/getting-started).

## Existing v1 workflows

The legacy SSH gateway moved to `pools.heaven.dev`. The v1 action still defaults to `heaven.dev`. If you deploy to an existing Heaven Computer, set both of these inputs under `with` on your deploy step. Keep your existing `computer` and `ssh-key` inputs.

```yaml
host: pools.heaven.dev
known-hosts: pools.heaven.dev ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKzUSsak9h/tVFoPa85ucL/sPyo+/JrqcBgvZgRyVs6o
```

If you use a different SSH host, keep its own verified host key. See the [legacy workflow](https://pools.heaven.dev/docs/github-actions) and [export your saved data](https://pools.heaven.dev/docs/snapshots#export) while you still have access. For help, contact support@heaven.dev.

[License](LICENSE)
