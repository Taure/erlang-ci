# Releases and Hex publishing

Tagging from conventional commits, publishing to Hex without a stored key, and build provenance.

## Release workflow

A reusable workflow that auto-tags and creates GitHub releases from conventional commits using [git-cliff](https://git-cliff.org/).

**How it works:**

1. Analyzes commits since the last tag
2. Determines the next semver (`feat:` → minor, `fix:` → patch, breaking → major)
3. Creates a git tag and pushes it
4. Creates a GitHub release with auto-generated changelog
5. Skips silently if no version bump is needed

**Usage:**

```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:

jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      otp-version: '29'

  release:
    needs: ci
    if: github.event_name == 'push'
    uses: Taure/erlang-ci/.github/workflows/release.yml@v2.14.5
    permissions:
      contents: write
    secrets: inherit
```

**Requirements:**

- Conventional commit messages (`feat:`, `fix:`, `chore:`, `docs:`, `refactor:`, `test:`)
- A `cliff.toml` in your project root (copy from this repo)

| Input | Default | Description |
|-------|---------|-------------|
| `cliff-config` | `cliff.toml` | Path to git-cliff config file |
| `runner` | `ubuntu-24.04` | Runner label for the release job |

| Output | Description |
|--------|-------------|
| `tag` | Tag this run created. Empty when it created none. |
| `released` | `"true"` when this run created a tag and a GitHub release, otherwise `"false"` |

## Publishing to Hex

`hex-publish.yml` publishes the tag that `release.yml` just created to [hex.pm](https://hex.pm), package and docs, using [Hex Workload Identity](https://hex.pm/docs/workload-identity). GitHub signs a short-lived OIDC token for the job, Hex exchanges it for a token that lasts 15 minutes and can publish one package. No `HEX_API_KEY` is stored anywhere.

It is opt-in. A repo that does not call `hex-publish.yml` is unaffected, and `release.yml` still needs `contents: write` only.

```yaml
name: Release

on:
  push:
    branches: [main]

jobs:
  release:
    uses: Taure/erlang-ci/.github/workflows/release.yml@v2.14.5
    permissions:
      contents: write

  hex-publish:
    needs: release
    if: needs.release.outputs.released == 'true'
    uses: Taure/erlang-ci/.github/workflows/hex-publish.yml@v2.14.5
    permissions:
      contents: read
      id-token: write
    with:
      tag: ${{ needs.release.outputs.tag }}
```

The two jobs must be in the same workflow run. A tag pushed with `GITHUB_TOKEN` starts no other workflow, so a separate `on: push: tags` workflow would never run, and Hex refuses tokens from `workflow_run`.

What the job does:

1. Fails unless the run was triggered by `push`, `workflow_dispatch` or `release`.
2. Checks out the tag with full history and refuses a tag that is not on the default branch.
3. Installs OTP and rebar3 from `.tool-versions` (or the inputs) without restoring any cache.
4. Fails if `HEX_API_KEY` is set, if OTP is older than 27, if rebar3 is older than 3.27.1, if rebar3_hex is older than 7.5, or if the version rebar3 computes differs from the tag.
5. Runs `rebar3 hex publish --yes`, which publishes the package and its docs with the same token.
6. Fails unless the release is then visible on hex.pm.

A push that produces no version bump creates no tag, so `released` is `"false"` and nothing is published. A failed publish fails the run. The tag and the GitHub release already exist at that point and are left alone, see [Re-running a failed publish](#re-running-a-failed-publish).

| Input | Default | Description |
|-------|---------|-------------|
| `tag` | required | Existing `vX.Y.Z` tag to publish |
| `environment` | `release` | GitHub environment named by the Hex workload identity |
| `otp-version` | | OTP version, 27 or later. Empty reads `.tool-versions`, or installs 29 when there is none |
| `rebar3-version` | `3` | Rebar3 version. Ignored when a version file is used |
| `version-file` | | Version file to read instead of `.tool-versions` |
| `wait-for-approval` | `false` | Wait for a staged release to be approved instead of failing |

### Requirements

- The package already exists on hex.pm. See [First release](#first-release).
- `rebar3_hex` 7.5 or later in `project_plugins`, for example `{rebar3_hex, "~> 7.5"}`, and a doc provider (`{hex, [{doc, ex_doc}]}`).
- OTP 27 or later and rebar3 3.27.1 or later in the publish job. A `.tool-versions` that pins an older rebar3 has to be raised.
- One application in `src/` with `{vsn, "git"}`, which is the one published. Other apps beside it under `apps/` or `lib/` are fine; an umbrella with no root app is not supported.
- The publish job runs in the workflow run that a `push` to the default branch started.

### One-time setup per package

Only the package owner can do these. Nothing here is automated.

**1. GitHub environment.** Hex requires an environment for a public repository. Create `release` in the calling repository and restrict it to the default branch:

```bash
gh api -X PUT repos/OWNER/REPO/environments/release --input - <<'JSON'
{"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
JSON
gh api -X POST repos/OWNER/REPO/environments/release/deployment-branch-policies \
  -f name=main -f type=branch
```

GitHub matches the branch rule against the ref that triggered the run, which is `refs/heads/main` for a push to `main`, not against the tag the job checks out.

**2. Workload identity on hex.pm.** Open the package, then Settings > Workload identities. This needs full ownership of the package and two-factor authentication on the Hex account.

| Field | Value |
|-------|-------|
| Repository owner | The GitHub user or organisation that owns the calling repository, for example `Taure` |
| Repositories | The calling repository's name without the owner, for example `shigoto` |
| Workflow | The file name of the workflow in the calling repository that contains the `hex-publish` job: `release.yml` for the snippet above, `ci.yml` when the jobs live in your CI workflow. Never `hex-publish.yml` |
| Environment | `release` |

Hex matches the calling workflow, not the reusable one, and the file name is case-sensitive. If you later move the jobs to another workflow file, add an identity for the new file name first.

**3. Staged publishing.** See the next section. For a fully automatic release it has to be off for the package.

**4. Old credentials.** Delete any `HEX_API_KEY` secret that was only there for publishing, and revoke that key on hex.pm. The publish job receives no secrets, so a leftover secret cannot reach it, but it is still a long-lived publishing credential.

### Who approves a release

Workload Identity removes the stored key. It does not add a human check. Pick one:

| Setup | What happens on a release | Who can publish |
|-------|---------------------------|-----------------|
| Environment restricted to the default branch, no reviewer, staged publishing off | Fully automatic. Every push to the default branch that bumps the version is on hex.pm a few minutes later | Anyone who can get a commit onto the default branch. Protect that branch |
| Environment with a required reviewer | The publish job waits in GitHub until a reviewer approves it. The tag and GitHub release are created before the approval | A reviewer, for each release |
| Staged publishing on for the package | The job uploads the release and Hex holds it. It is not in the registry until an owner approves it on hex.pm with a 2FA code. A staged release expires after seven days | A package owner, for each release |

Staged publishing is a package setting under Settings > Staged publishing on hex.pm. It is off for packages that existed before it was introduced and on by default for new public packages, so check it after a first release. Changing it needs 2FA.

With staged publishing on and `wait-for-approval: false`, the publish job fails with a message that the release is staged, because nothing reached the registry. Approving the staged release on hex.pm completes it and needs no re-run. With `wait-for-approval: true` the job passes `--wait` to rebar3, waits up to six hours, and fails if the release is rejected or expires.

Hex can also switch on an emergency publishing mode during an incident. Every release published from CI is then staged, whatever the package setting.

### First release

A workload identity cannot create a package or publish its first release. Publish the first version from your own machine with `rebar3 hex publish` and your Hex account, then add the workload identity. New public packages start with staged publishing on.

### Re-running a failed publish

A failed publish leaves the tag and the GitHub release in place and the run red. Fix the cause, then use **Re-run failed jobs** on that run. Only `hex-publish` runs again, with the tag from the first attempt, so no second tag is created. If the package was published and only the docs failed, the re-run publishes the docs alone.

Do not use **Re-run all jobs**: `release` then finds nothing to bump, reports `released: "false"`, and the publish is skipped.

GitHub keeps a run re-runnable for 30 days. To publish an existing tag after that, or after a failed `release` job, give the calling workflow a manual trigger:

```yaml
on:
  push:
    branches: [main]
  workflow_dispatch:
    inputs:
      hex-tag:
        description: 'Existing tag to publish to Hex'
        type: string
        required: true

jobs:
  release:
    if: github.event_name == 'push'
    uses: Taure/erlang-ci/.github/workflows/release.yml@v2.14.5
    permissions:
      contents: write

  hex-publish:
    needs: release
    if: ${{ !cancelled() && (needs.release.outputs.released == 'true' || (github.event_name == 'workflow_dispatch' && inputs.hex-tag != '')) }}
    uses: Taure/erlang-ci/.github/workflows/hex-publish.yml@v2.14.5
    permissions:
      contents: read
      id-token: write
    with:
      tag: ${{ inputs.hex-tag || needs.release.outputs.tag }}
```

Run it from the default branch. The environment's branch rule refuses any other ref.

### Troubleshooting

| Symptom | Cause |
|---------|-------|
| The calling workflow fails at startup with `is requesting 'id-token: write', but is only allowed 'id-token: none'` | The `hex-publish` job in the calling workflow does not grant `id-token: write` |
| `HEX_API_KEY is set` | A key is in the job's environment. rebar3 would publish with it instead of Workload Identity |
| `access_denied`, no matching workload identity | The identity's repository, workflow file name or environment does not match the run. The workflow is the calling file (`release.yml`, `ci.yml`), matched case-sensitively |
| `access_denied` on a public repository with the right file name | The identity has no environment, or the job's environment has another name than the identity's |
| `Hex rejects OIDC tokens from workflow_run runs` | The publish was started by `workflow_run` or `pull_request_target`. Move it into the run started by the `push` |
| The publish job fails before its first step with an environment protection rules error | The ref that triggered the run is not allowed by the environment's branch rule |
| `rebar3_hex ... is too old` or `rebar3_hex is not a plugin` | Add `{rebar3_hex, "~> 7.5"}` to `project_plugins` |
| `Workload Identity needs OTP 27 or later` | Raise the OTP version in `.tool-versions` or pass `otp-version` |
| `Workload Identity needs rebar3 3.27.1 or later`. On v2.3.0: `Uncaught error in rebar_core` right after the Code of Conduct lines | rebar3 before 3.27.1 has no Workload Identity support. Raise `rebar` in `.tool-versions` or pass `rebar3-version` |
| `rebar3 computes version ... which does not match` | `vsn` is not `"git"`, or a newer tag exists than the one being published |
| `is staged on hex.pm and is not in the registry` | Staged publishing is on. Approve the release on hex.pm, or turn the setting off |
| Publishing fails because the package does not exist | The first release has to be published by hand |

## Hex provenance

`hex-provenance.yml` signs a [SLSA build provenance](https://slsa.dev/provenance) attestation for a Hex release, so anyone holding the tarball can check that it was built from a tag of your repository by your CI. It rebuilds the package tarball from the tag and attests it only when its sha256 equals the checksum hex.pm serves for that release. That checksum is the one `rebar.lock` records, so a lock file entry can be traced back to a commit.

The rebuild works because Hex tarballs are reproducible: a tarball holds source and metadata, not compiled code, so the same commit and the same `rebar3_hex` give the same bytes. The job never signs a tarball it did not rebuild, and never signs one that differs from what Hex serves.

It is opt-in and separate from `hex-publish.yml`, so callers of that workflow do not have to grant `attestations: write`.

```yaml
  hex-provenance:
    needs: [release, hex-publish]
    if: needs.release.outputs.released == 'true'
    uses: Taure/erlang-ci/.github/workflows/hex-provenance.yml@v2.14.5
    permissions:
      contents: read
      id-token: write
      attestations: write
    with:
      tag: ${{ needs.release.outputs.tag }}
```

To attest releases that already exist, call it from a `workflow_dispatch` run with each tag. It needs no Hex credentials.

What the job does:

1. Fails unless the run was triggered by `push`, `workflow_dispatch` or `release`, or if the tag is not on the default branch.
2. Installs OTP and rebar3 from `.tool-versions` (or the inputs) without restoring any cache.
3. Reads the release from the hex.pm API, waiting up to a minute for a release that was just published. Fails if it is not there, or if Hex recorded that it was published by a workflow in another repository.
4. Runs `rebar3 hex build package` and fails unless the tarball's sha256 equals the Hex checksum.
5. Attests the tarball with [`actions/attest-build-provenance`](https://github.com/actions/attest-build-provenance). For a public repository the signature is logged in the public Sigstore transparency log.

| Input | Default | Description |
|-------|---------|-------------|
| `tag` | required | Existing `vX.Y.Z` tag whose Hex release to attest |
| `otp-version` | | OTP version. Empty reads `.tool-versions`, or installs 29 when there is none |
| `rebar3-version` | `3` | Rebar3 version. Ignored when a version file is used |
| `version-file` | | Version file to read instead of `.tool-versions` |

Outputs: `digest`, the sha256 that was attested, and `attestation-url`.

### Verifying a release

```bash
curl -sO https://repo.hex.pm/tarballs/rebar3_audit-0.5.2.tar
gh attestation verify rebar3_audit-0.5.2.tar --repo Taure/rebar3_audit \
  --signer-workflow Taure/erlang-ci/.github/workflows/hex-provenance.yml
```

`--signer-workflow` is required. The certificate is issued to this reusable workflow, not to a workflow in the package's repository, so `--repo` alone fails with `verifying with issuer "sigstore.dev"`.

The certificate records the commit of the run that signed it. For an attestation signed right after `hex-publish`, that is the tagged commit. For one signed later from `workflow_dispatch`, it is the commit the run was dispatched from; the tag is in the run's `tag` input, linked from the attestation's run URL.

### When the rebuild differs

| Cause | Fix |
|-------|-----|
| `rebar3_hex` resolved to a version that writes different metadata than the one that published | Pin `rebar3_hex` in `project_plugins` to the version the release was published with |
| A file in the package is generated or ignored by git, so the checkout does not have it | Commit it, or build it in the project's `pre_hooks` |
| The release was published by hand from a working tree that differed from the tag | Nothing to attest. The next release from CI will match |

Private repositories need a GitHub plan that supports artifact attestations.
