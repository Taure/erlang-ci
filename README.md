# erlang-ci

erlang-ci is a set of reusable GitHub Actions workflows that gives an Erlang/OTP project its CI, releases and Hex publishing from one pinned line of YAML.

[![Test](https://github.com/Taure/erlang-ci/actions/workflows/test.yml/badge.svg)](https://github.com/Taure/erlang-ci/actions/workflows/test.yml)
[![License](https://img.shields.io/github/license/Taure/erlang-ci.svg)](LICENSE)

## What is erlang-ci?

`ci.yml` compiles once, then runs fmt, xref, dialyzer, eunit and whichever of
Common Test, ELP, audit, SBOM scan, mutation testing and ex_doc you enable, in
parallel, and ends in one `CI OK` check. `release.yml` tags and releases from
conventional commits, and `hex-publish.yml` and `hex-provenance.yml` publish
to Hex without a stored key. Each tool is also a standalone composite action.

```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:

jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.6
    permissions:
      contents: write
      pull-requests: write
    with:
      version-file: '.tool-versions'
      enable-ct: true
      enable-audit: true
      enable-coverage: true
      enable-elp-eqwalize: true

  release:
    needs: ci
    if: github.event_name == 'push'
    uses: Taure/erlang-ci/.github/workflows/release.yml@v2.14.6
    permissions:
      contents: write
```

## Quick start

1. Save the workflow above as `.github/workflows/ci.yml`. Use
   `otp-version: '29'` in place of `version-file` if you have no
   `.tool-versions`, and drop the `release` job if you tag by hand.
2. Add the plugins for the steps you turn on to `rebar.config`: `erlfmt` for
   the default fmt step, and for example `rebar3_audit` for `enable-audit` and
   `covertool` for `enable-coverage`. The
   [step reference](docs/pipeline.md#step-reference) lists each one.
3. Push a pull request, then require the check `ci / CI OK` in a branch
   ruleset, as in [required status check](docs/pipeline.md#required-status-check).

## Why erlang-ci

- **One line per repo** - the 50 to 120 lines of setup, caching and tool YAML
  every Erlang repo copies, kept in one place and pinned.
- **One required check** - `CI OK` passes when every job succeeded or was
  skipped, so the ruleset survives OTP matrices, shards and docs-only pull
  requests.
- **Scoped to where it pays** - fmt, xref, dialyzer, ELP and mutation testing
  run on pull requests only, where they can still stop a merge.
- **Supply chain checks built in** - rebar3_audit with OTP advisories,
  reachability and Hex provenance, a CycloneDX SBOM scanned by Trivy, and an
  ELP gate that fails closed.
- **Releases from pull request titles** - git-cliff tags the release, and the
  semver check fails a `fix:` that removes an export.
- **Hex publishing with no stored key** - Hex Workload Identity, and a
  provenance attestation signed only after CI rebuilt the tarball byte for
  byte.
- **Pinned and immutable** - release tags cannot be moved or deleted,
  third-party actions are SHA-pinned, and the workflows are scanned by zizmor
  and actionlint on every pull request.

## Common inputs

| Input | Default | Description |
|-------|---------|-------------|
| `otp-version` | `29` | Erlang/OTP version |
| `version-file` | | Read versions from `.tool-versions` or `mise.toml` |
| `otp-matrix` | | JSON array of OTP versions for eunit and ct, e.g. `'["28","29"]'` |
| `enable-fmt`, `enable-xref`, `enable-dialyzer`, `enable-eunit` | `true` | The default steps |
| `enable-ct` | `false` | Run `rebar3 ct` |
| `extra-services-compose` | | `docker-compose.yml` to start before eunit, ct, mutate and the doc examples |
| `pre-test-command` | | Shell command to run before tests, e.g. migrations |
| `enable-elp-lint`, `enable-elp-eqwalize` | `false` | ELP lint and eqWAlizer |
| `enable-audit` | `false` | `rebar3 audit`, with `audit-otp`, `audit-reachability` and `audit-provenance` |
| `enable-sbom`, `enable-sbom-scan` | `false` | CycloneDX SBOM, scanned with Trivy |
| `enable-mutate` | `false` | `rebar3 mutate`, with `mutate-diff` and `mutate-min-score` |
| `enable-coverage` | `false` | Coverage through covertool, in the PR comment |
| `enable-ex-doc` | `false` | `rebar3 ex_doc`; its warnings fail the job (`ex-doc-warnings-as-errors`) |
| `enable-doctest` | `true` | Run the examples in the docs with `rebar3 proctor doctest` (OTP 29) |
| `enable-semver-check` | `false` | Fail a PR whose title plans a smaller bump than its API change |
| `enable-dependency-submission` | `false` | Deprecated, no effect in `ci.yml`; call `dependency-submission.yml` with `contents: write` |
| `eunit-shards`, `ct-shards` | `1` | Split tests across parallel jobs with proctor |
| `runner` | `ubuntu-24.04` | Runner label for every job |
| `light-runner` | `runner` | Runner label for the jobs that install no OTP |

Secrets `ssh-key` and `hex-api-key` fetch private git and Hex dependencies.
[Every input](docs/inputs.md) is in the reference.

## Documentation

- [The CI pipeline](docs/pipeline.md): jobs, PR and main scoping, `CI OK`, docs-only skip, semver check, the PR comment
- [Inputs](docs/inputs.md): every input and secret
- [Releases and Hex publishing](docs/releases.md): `release.yml`, `hex-publish.yml`, provenance
- [Examples](docs/examples.md): caller workflows, custom jobs, standalone actions, templates
- [Security](docs/security.md): pinning, immutable tags and workflow permissions

Pin an exact `@vX.Y.Z`; there are no floating major tags. Release notes are
on [GitHub Releases](https://github.com/Taure/erlang-ci/releases).

## Licence

Apache-2.0. See [LICENSE](LICENSE).
