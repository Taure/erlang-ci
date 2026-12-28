# Inputs

Every input and secret of the reusable `ci.yml` and the setup action.

## Inputs reference

### Versions

| Input | Default | Description |
|-------|---------|-------------|
| `otp-version` | `29` | Erlang/OTP version. A major such as `29` installs its latest patch release; pin `29.2` or later to get the OTP 29.2 security fixes |
| `rebar3-version` | `3` | Rebar3 version |
| `version-file` | - | Read versions from `.tool-versions` or `mise.toml` |
| `version-type` | - | Version match type (`strict` or `loose`). Defaults to `strict` when `version-file` is set |
| `otp-matrix` | - | JSON array of OTP versions for matrix testing (e.g. `'["28","29"]'`). When empty, eunit and ct run on the `version-file` OTP if set, else `otp-version` |

### Runner

| Input | Default | Description |
|-------|---------|-------------|
| `runner` | `ubuntu-24.04` | Runner label for every job. See [Self-hosted runner](examples.md#self-hosted-runner-private-repositories) |
| `light-runner` | `''` | Runner label for Detect changes, Prepare checks, No New Suppressions, Summary and CI OK. Empty uses `runner` |

### Docs-only skip

| Input | Default | Description |
|-------|---------|-------------|
| `skip-paths` | `docs/** **.md guides/** LICENSE .gitignore` | Whitespace-separated globs. A pull request that changes only matching paths skips every job but `CI OK`. `*` stays within a directory, `**` crosses them. `''` runs everything. See [Docs-only pull requests](pipeline.md#docs-only-pull-requests) |

### Steps

| Input | Default | Description |
|-------|---------|-------------|
| `enable-fmt` | `true` | Run `rebar3 fmt --check` |
| `enable-xref` | `true` | Run `rebar3 xref` |
| `enable-dialyzer` | `true` | Run `rebar3 dialyzer` (with PLT caching) |
| `enable-eunit` | `true` | Run `rebar3 eunit` |
| `enable-ct` | `false` | Run `rebar3 ct` |
| `enable-ex-doc` | `false` | Run `rebar3 ex_doc` |
| `ex-doc-warnings-as-errors` | `true` | Fail when `rebar3 ex_doc` prints a warning, such as a reference to a removed function. See [Documentation checks](pipeline.md#documentation-checks) |
| `enable-doctest` | `true` | Run the shell sessions in `-moduledoc`/`-doc` text and the Markdown docs with `rebar3 proctor doctest`. OTP 29 or later; older OTP skips with a notice |
| `proctor-plugin-ref` | `0.11.4` | proctor to install for `enable-doctest`: an exact Hex version, or a git tag or ref of Taure/proctor. Ignored when `rebar.config` declares proctor as a plugin |
| `enable-lint` | `false` | Run `rebar3 lint` (requires the `rebar3_lint` plugin) |
| `enable-hank` | `false` | Run `rebar3 hank` (requires the `rebar3_hank` plugin) |
| `enable-sheldon` | `false` | Run `rebar3 spellcheck` (requires the `rebar3_sheldon` plugin) |
| `enable-audit` | `false` | Run `rebar3 audit` (dep vulnerability scanning) |
| `audit-level` | `low` | Minimum severity to fail on (`critical`, `high`, `medium`, `low`) |
| `audit-ignores` | - | GHSA IDs to skip (space- or comma-separated). For unpatched advisories that do not apply; document each in SECURITY.md. |
| `audit-otp` | `false` | Also audit the OTP applications the project runs on (rebar3_audit >= 0.3) |
| `audit-otp-version` | - | Audit this OTP release (e.g. `29.1.3`) instead of the installed one; implies `audit-otp`. Fails if rebar3_audit is older than 0.8 |
| `audit-reachability` | `false` | Rule out findings whose vulnerable code nothing references; they are reported but do not fail (rebar3_audit >= 0.4) |
| `audit-provenance` | `false` | Verify the build provenance attestations of Hex dependencies; one that does not verify fails, a dependency without one does not. Fails if rebar3_audit is older than 0.6 |
| `enable-semver-check` | `false` | Fail a pull request whose title plans a smaller semver bump than its API change needs. See [Semver check](pipeline.md#semver-check) |
| `semver-plugin-ref` | `0.1.0` | rebar3_semver to install: an exact Hex version, or a git tag or ref of Taure/rebar3_semver. Ignored when `rebar.config` declares the plugin |
| `enable-coverage` | `false` | Coverage via covertool (reported in PR summary) |
| `enable-sbom` | `false` | Generate CycloneDX SBOM via `rebar3 sbom` |
| `enable-sbom-scan` | `false` | Scan SBOM for vulnerabilities using Trivy (requires `enable-sbom`) |
| `enable-dependency-submission` | `false` | Deprecated, no effect in `ci.yml`: `ci.yml` requests only `contents: read`. Call `dependency-submission.yml` from a trusted workflow with `contents: write` |
| `enable-mutate` | `false` | Run mutation testing via `rebar3 mutate` |
| `mutate-min-score` | - | Minimum mutation score (0-100), fail if below |
| `mutate-test-framework` | `eunit` | Test framework for mutation testing (`eunit` or `ct`) |
| `mutate-diff` | `false` | Only mutate lines changed in the PR (requires rebar3_mutate >= 0.4.0) |
| `mutate-args` | - | Extra args for `rebar3 mutate` |
| `enable-elp-lint` | `false` | Run ELP lint checks |
| `enable-elp-eqwalize` | `false` | Run ELP eqWAlizer type checking |
| `elp-eqwalize-scope` | `all` | `all` fails on any eqWAlizer error; `diff` fails only on errors in modules the pull request touched |
| `elp-version` | `2026-08-10` | ELP release tag. The first with an OTP 29 binary; it ships no OTP 26 one, so a project on OTP 26 passes `2026-02-27` |
| `enable-suppression-guard` | `true` | Fail a PR that adds `eqwalizer:fixme` or `-dialyzer(nowarn_...)` |
| `enable-summary` | `true` | Deprecated, no effect in `ci.yml`: its job needs `pull-requests: write`. Call `summary.yml` from a workflow that grants `pull-requests: write`, passing the jobs' JSON outputs as its inputs |

### Custom setup

| Input | Default | Description |
|-------|---------|-------------|
| `pre-test-command` | - | Shell command to run before tests (e.g., DB migrations, Kafka topic creation) |
| `extra-services-compose` | - | Path to a Docker Compose file, started with `docker compose up -d --wait` in the eunit, CT and mutation testing jobs. There are no built-in services: PostgreSQL, Kafka and the like go in this file |

`pre-test-command` runs in eunit, CT, and mutation testing jobs after the `extra-services-compose` services are up:

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.6
    with:
      otp-version: '29'
      enable-ct: true
      extra-services-compose: docker-compose.test.yml
      pre-test-command: |
        rebar3 kura migrate
        ./scripts/create_kafka_topics.sh
```

`extra-services-compose` starts the services the tests need. `--wait` blocks until each one is running, or healthy when it has a `healthcheck`. erlang-ci sets no connection variables; the tests use the ports the file publishes on `localhost`:

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.6
    with:
      otp-version: '29'
      enable-ct: true
      extra-services-compose: docker-compose.test.yml
```

### Caching (composite action only)

| Input | Default | Description |
|-------|---------|-------------|
| `cache-key-prefix` | `erlang-ci` | Custom cache key prefix for cache isolation |

### Test configuration

| Input | Default | Description |
|-------|---------|-------------|
| `ct-config` | - | Path to CT sys.config file |
| `ct-args` | - | Extra args for `rebar3 ct` |
| `eunit-args` | - | Extra args for `rebar3 eunit` (e.g. `--module=foo_tests`) |
| `rebar3-compile-args` | - | Extra args for `rebar3 compile` |
| `eunit-shards` | `1` | Split EUnit across this many parallel jobs. Needs the `proctor` plugin, see [Sharding tests](examples.md#sharding-tests) |
| `ct-shards` | `1` | Split Common Test across this many parallel jobs. Needs the `proctor` plugin |

### Secrets (reusable workflow)

| Secret | Description |
|--------|-------------|
| `ssh-key` | SSH private key for accessing private git dependencies |
| `hex-api-key` | Hex.pm API key for accessing private packages |

For projects with private rebar3 deps (`{dep, {git, "git@github.com:org/repo.git", ...}}`), pass an SSH key so `rebar3 compile` can fetch them:

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.6
    secrets:
      ssh-key: ${{ secrets.PRIVATE_DEPS_SSH_KEY }}
    with:
      otp-version: '29'
```

The composite action accepts `ssh-key` as an input:

```yaml
steps:
  - uses: actions/checkout@v4
  - uses: Taure/erlang-ci@v2.14.6
    with:
      otp-version: '29'
      ssh-key: ${{ secrets.PRIVATE_DEPS_SSH_KEY }}
  - run: rebar3 compile
```

For private Hex packages, pass `hex-api-key`:

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.6
    secrets:
      hex-api-key: ${{ secrets.HEX_API_KEY }}
    with:
      otp-version: '29'
```

Both secrets can be combined:

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.6
    secrets:
      ssh-key: ${{ secrets.PRIVATE_DEPS_SSH_KEY }}
      hex-api-key: ${{ secrets.HEX_API_KEY }}
    with:
      otp-version: '29'
```
