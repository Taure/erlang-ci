# Examples

Caller workflows for common project shapes, custom jobs, the standalone actions and templates.

## Examples

### Simple library

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      otp-version: '29'
```

### Library with OTP version matrix

Tests run on all OTP versions. Dialyzer, xref, and fmt run on the primary version only.

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      otp-version: '29'
      otp-matrix: '["28", "29"]'
```

### Web application with PostgreSQL

When `postgres: true` is set, eunit, CT, and mutation testing jobs get a PostgreSQL service container with built-in health checks (the job waits until PostgreSQL is ready). PG connection details are available as environment variables (`PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD`, `PGDATABASE`).

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      otp-version: '29'
      enable-ct: true
      postgres: true
      postgres-version: '17'
      postgres-db: 'myapp_test'
```

### Application with Kafka

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      otp-version: '29'
      enable-ct: true
      kafka: true
```

Kafka runs in KRaft mode (no ZooKeeper) with built-in health checks. It is available at `localhost:9092`. The environment variables `KAFKA_HOST` and `KAFKA_PORT` are set for test configuration.

### Application with PostgreSQL and Kafka

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      otp-version: '29'
      enable-ct: true
      postgres: true
      kafka: true
```

### Library with mutation testing

Mutation testing verifies your tests can detect real bugs by introducing small code changes (mutants) and checking that tests catch them. On PRs, only changed code is mutated via `--diff`.

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      otp-version: '29'
      enable-mutate: true
      mutate-min-score: '80'
```

Set `mutate-min-score` to fail the build if the mutation score drops below a threshold. Use `mutate-test-framework: ct` if your tests are Common Test suites.

### Full pipeline with everything enabled

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    permissions:
      contents: write
      pull-requests: write
    secrets: inherit
    with:
      otp-version: '29'
      otp-matrix: '["28", "29"]'
      enable-ct: true
      enable-ex-doc: true
      enable-audit: true
      enable-lint: true
      enable-hank: true
      enable-sheldon: true
      enable-coverage: true
      enable-sbom: true
      enable-sbom-scan: true
      enable-dependency-submission: true
      enable-mutate: true
      mutate-min-score: '80'
      postgres: true

  release:
    needs: ci
    if: github.event_name == 'push'
    uses: Taure/erlang-ci/.github/workflows/release.yml@v2.14.5
    permissions:
      contents: write
    secrets: inherit
```

**Required rebar.config plugins for the full pipeline:**

```erlang
{project_plugins, [
    erlfmt,
    rebar3_ex_doc,
    rebar3_lint,
    rebar3_hank,
    rebar3_sheldon,
    rebar3_audit,
    covertool,
    rebar3_sbom,
    rebar3_mutate
]}.

{cover_enabled, true}.
```

### Enterprise application with private deps, custom services, and pre-test setup

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    permissions:
      contents: write
      pull-requests: write
    secrets:
      ssh-key: ${{ secrets.PRIVATE_DEPS_SSH_KEY }}
      hex-api-key: ${{ secrets.HEX_API_KEY }}
    with:
      otp-version: '29'
      enable-ct: true
      enable-audit: true
      enable-coverage: true
      enable-sbom: true
      enable-sbom-scan: true
      postgres: true
      postgres-db: 'myapp_test'
      kafka: true
      extra-services-compose: docker-compose.test.yml
      pre-test-command: |
        rebar3 kura migrate
        ./scripts/create_kafka_topics.sh
```

Services (PostgreSQL, Kafka) use native GitHub Actions service containers with built-in health checks - the job won't start until all services are healthy. The `extra-services-compose` input is the escape hatch for additional services (authz-mock, fake-gcs-server, etc.) that aren't built in.

### Sharding tests

A slow test run can be split across parallel jobs with
[proctor](https://hex.pm/packages/proctor). Add the plugin to the project:

```erlang
{project_plugins, [{proctor, "0.3.0"}]}.
```

and say how many jobs each kind gets:

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      enable-ct: true
      ct-shards: 3
      eunit-shards: 2
```

Each job runs `rebar3 proctor ct --shard I/N` (or `eunit`), so every suite
and module lands in exactly one job. The jobs are named `Common Test [1/3]`
and so on; a branch protection rule that names `Common Test` has to name the
shards instead.

Shards are evened out by run time when the repository holds a
`proctor.timings` file, which `rebar3 proctor ct --record` and
`rebar3 proctor eunit --record` write. Without it each shard gets the same
number of suites. `rebar3 proctor ct --times` shows which suites take the
time; one suite that takes longer than all the others together caps what
sharding can save.

With `enable-coverage` the coverdata of every shard is merged, as it is for
an `otp-matrix`.

### Self-hosted runner (private repositories)

GitHub bills Actions minutes on private repositories. Point every job at a
self-hosted runner instead:

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      runner: homelab
```

`runner` takes one label. `release.yml` takes the same input.

Keep public repositories on the default `ubuntu-24.04`. On a public
repository a self-hosted runner runs code from any fork's pull request.

The runner has to provide what the GitHub-hosted image does for these jobs:

- `ImageOS=ubuntu24` in the runner's environment. `erlef/setup-beam` reads it
  to choose an OTP build and fails without it.
- `bash`, `curl`, `git`, `jq`, `python3`, `xz`, `gh`, and Docker with the
  compose plugin (`services:`, `extra-services-compose`).

### Auto-detect .tool-versions

If your project has a `.tool-versions` file, it will be used automatically - no configuration needed:

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
```

A version file is matched `strict`, so an exact pin such as `erlang 29.0.2` keeps installing that patch. Raise it to `29.2` or later to pick up the security fixes in [OTP 29.2](https://github.com/erlang/otp/releases/tag/OTP-29.2).

You can also point to a specific file explicitly:

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      version-file: 'mise.toml'
```

### Standalone composite actions

Individual tools are available as composite actions. Each assumes you've already run the setup action. Use them to build custom pipelines without the full reusable workflow.

| Action | Description |
|--------|-------------|
| `Taure/erlang-ci` | Setup: OTP, rebar3, caching |
| `Taure/erlang-ci/dialyzer` | PLT caching + `rebar3 dialyzer` |
| `Taure/erlang-ci/elp` | ELP install + lint and/or eqWAlize |
| `Taure/erlang-ci/audit` | `rebar3 audit`, optionally with `otp`, `otp-version`, `reachability` and `provenance`, with JSON output |
| `Taure/erlang-ci/sbom` | CycloneDX SBOM + Trivy vulnerability scan |
| `Taure/erlang-ci/mutate` | Mutation testing with `rebar3 mutate` |

**Example: dialyzer + ELP in a custom workflow**

```yaml
steps:
  - uses: actions/checkout@v4
  - uses: Taure/erlang-ci@v2.14.5
    with:
      otp-version: '29'
  - run: rebar3 compile
  - uses: Taure/erlang-ci/dialyzer@v2.14.5
    with:
      otp-version: '29'
  - uses: Taure/erlang-ci/elp@v2.14.5
    with:
      mode: both
```

The ELP gate fails closed. eqWAlize passes only when elp exits 0, reports how many modules it processed, and at least one of them is a source file in the repo; a project elp cannot load fails the job instead of reporting zero errors. Set `allow-empty: 'true'` only for a repo with no Erlang to check. Lint fails when elp exits non-zero without diagnostics or prints output that is not diagnostic JSON.

**Example: audit + SBOM scan**

```yaml
steps:
  - uses: actions/checkout@v4
  - uses: Taure/erlang-ci@v2.14.5
    with:
      otp-version: '29'
  - run: rebar3 compile
  - uses: Taure/erlang-ci/audit@v2.14.5
    id: audit
    with:
      level: high
      otp: 'true'           # also audit OTP itself (rebar3_audit >= 0.3)
      # otp-version: '29.1.3'  # audit the OTP you ship instead (rebar3_audit >= 0.8)
      reachability: 'true'  # rule out unreachable findings (rebar3_audit >= 0.4)
      provenance: 'true'    # verify Hex build attestations (rebar3_audit >= 0.6)
  - uses: Taure/erlang-ci/sbom@v2.14.5
    with:
      scan: 'true'
      github-token: ${{ github.token }}
```

Each action exposes structured JSON outputs for integration with custom reporting.

### Standalone setup action

If you prefer writing your own workflow but want the setup and caching handled:

```yaml
steps:
  - uses: actions/checkout@v4
  - uses: Taure/erlang-ci@v2.14.5
    with:
      otp-version: '29'
  - run: rebar3 compile
  - run: rebar3 eunit
```

The setup action handles:
- Installing Erlang/OTP and rebar3 via [erlef/setup-beam](https://github.com/erlef/setup-beam)
- Caching `~/.cache/rebar3` (hex packages, plugins)
- Caching `_build` (compiled dependencies), keyed on the resolved OTP version, `rebar.config` and `rebar.lock`. A cache built on another OTP version is never restored.

Plugins, and git deps that track a branch without a `rebar.lock` pin (deps in a profile other than default, or any dep in a repo with no lock), are dropped from the restored `_build` so rebar3 fetches them fresh. Pin them to a tag or ref to keep builds reproducible.

## Extending with custom jobs

Reusable workflows run as complete jobs - you cannot inject steps into them. Instead, add your own jobs **alongside** the reusable workflow and use `needs:` to control execution order.

### How `needs:` chaining works

Every job in a workflow file runs in parallel by default. Adding `needs: job_name` makes a job wait until `job_name` completes successfully. This is how you build a pipeline:

```
ci ──► black-box ──► release
```

```yaml
jobs:
  ci:                              # 1. runs first (no needs)
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      otp-version: '29'

  black-box:                       # 2. runs after ci passes
    needs: ci
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: Taure/erlang-ci@v2.14.5
        with:
          otp-version: '29'
      - run: rebar3 release
      - run: ./scripts/black_box_tests.sh

  release:                         # 3. runs after black-box passes, only on merge
    needs: black-box
    if: github.event_name == 'push'
    uses: Taure/erlang-ci/.github/workflows/release.yml@v2.14.5
    permissions:
      contents: write
```

You can require multiple jobs with a list - the job waits for all of them:

```
       ┌─ ci ──────────┐
start ─┤               ├─► deploy
       └─ security ────┘
```

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    with:
      otp-version: '29'

  security:                        # runs in parallel with ci
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: company/security-scanner@v2

  deploy:                          # waits for both ci AND security
    needs: [ci, security]
    if: github.event_name == 'push'
    runs-on: ubuntu-latest
    steps:
      - uses: company/deploy-action@v1
```

### Full example: CI → black-box → deploy → release

```
ci ──► black-box ──► deploy-staging ──► release
```

```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:

jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    permissions:
      contents: write
      pull-requests: write
    with:
      otp-version: '29'
      enable-ct: true
      enable-audit: true
      postgres: true

  black-box:
    needs: ci
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: Taure/erlang-ci@v2.14.5
        with:
          otp-version: '29'
      - run: rebar3 release
      - run: ./scripts/black_box_tests.sh

  deploy-staging:
    needs: black-box
    if: github.event_name == 'push'
    runs-on: ubuntu-latest
    steps:
      - uses: company/deploy-action@v1
        with:
          environment: staging

  release:
    needs: deploy-staging
    if: github.event_name == 'push'
    uses: Taure/erlang-ci/.github/workflows/release.yml@v2.14.5
    permissions:
      contents: write
```

### Company-internal reusable workflow wrapping erlang-ci

For organizations that want to enforce additional steps across all repos, create an internal wrapper workflow. Reusable workflows can nest up to 10 levels deep.

```yaml
# company/.github/workflows/erlang-ci.yml
name: Company Erlang CI

on:
  workflow_call:
    inputs:
      otp-version:
        type: string
        default: '29'
      enable-ct:
        type: boolean
        default: false
      postgres:
        type: boolean
        default: false
      pre-test-command:
        type: string
        default: ''
      extra-services-compose:
        type: string
        default: ''

jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
    permissions:
      contents: write
      pull-requests: write
    secrets: inherit  # passes ssh-key, hex-api-key from caller
    with:
      otp-version: ${{ inputs.otp-version }}
      enable-ct: ${{ inputs.enable-ct }}
      enable-audit: true
      enable-dependency-submission: true
      postgres: ${{ inputs.postgres }}
      pre-test-command: ${{ inputs.pre-test-command }}
      extra-services-compose: ${{ inputs.extra-services-compose }}

  compliance:
    needs: ci
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: company/license-checker@v1
      - uses: company/sbom-attestation@v1
```

Individual repos then call the company wrapper with minimal config:

```yaml
jobs:
  ci:
    uses: company/.github/workflows/erlang-ci.yml@v1
    secrets: inherit
    with:
      otp-version: '29'
      enable-ct: true
      postgres: true
      pre-test-command: |
        rebar3 kura migrate
```

### Using the composite action for full control

When the reusable workflow is too opinionated, use the composite action directly and build your own pipeline:

```yaml
jobs:
  build-and-test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: Taure/erlang-ci@v2.14.5
        with:
          otp-version: '29'
      - run: rebar3 compile
      - run: rebar3 fmt --check
      - run: rebar3 xref
      - run: rebar3 eunit
      # Add whatever custom steps you need
      - run: ./scripts/custom_checks.sh
      - uses: company/notify-slack@v1
        if: failure()
```

### Choosing the right approach

| Approach | When to use |
|----------|-------------|
| **Reusable workflow only** | Standard Erlang library, no custom steps needed |
| **Reusable workflow + extra jobs** | Need to add steps before/after the standard pipeline |
| **Company wrapper workflow** | Enforce org-wide policies across all repos |
| **Composite action only** | Need full control over job structure and step order |

## Templates

### Migration rollback testing

A Common Test suite template for testing Kura migration rollbacks is available at [`templates/migration_rollback_SUITE.erl`](../templates/migration_rollback_SUITE.erl). It rolls back every migration one by one, verifies a clean state, then re-applies all migrations.

### cliff.toml

A default git-cliff config for conventional commits is available at [`cliff.toml`](../cliff.toml). Copy it to your project root to use with the release workflow.

## Real-world usage

These projects use erlang-ci:

| Project | Config |
|---------|--------|
| [Nova](https://github.com/novaframework/nova) | OTP matrix 26/27/28, fmt, + nova_request_app integration |
| [Kura](https://github.com/Taure/kura) | PostgreSQL, CT, eunit, ex_doc, audit, coverage, SBOM, dependency submission, auto-release |
| [rebar3_fly](https://github.com/Taure/rebar3_fly) | OTP matrix 27/28, ex_doc |
| [rebar3_kura](https://github.com/Taure/rebar3_kura) | OTP matrix 27/28 |
| [rebar3_audit](https://github.com/Taure/rebar3_audit) | Standard + custom dogfood job |

## What this replaces

Instead of copying 50-120 lines of boilerplate YAML into every Erlang project:

```yaml
# before: setup-beam, cache config, compile, fmt, xref, dialyzer, eunit...
# repeated in every repo, drifting apart over time

# after:
uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.5
with:
  otp-version: '29'
```
