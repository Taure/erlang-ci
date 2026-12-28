# The CI pipeline

What `ci.yml` runs, when, and what it reports on a pull request.

## CI pipeline

After compile, all enabled steps run in parallel:

```
                    ┌─ fmt ─────────────────────┐
                    ├─ xref ────────────────────┤
                    ├─ dialyzer ────────────────┤
                    ├─ lint ────────────────────┤
                    ├─ hank ────────────────────┤
                    ├─ sheldon ─────────────────┤
                    ├─ audit ───────────────────┤
compile ──────────► ├─ eunit ───────────────────┤
                    ├─ ct ──────────────────────┤
                    ├─ coverage ────────────────┤
                    ├─ sbom ────────────────────┤
                    ├─ mutate ──────────────────┤
                    └───────────────────────────┘
```

Documentation (ex_doc and the doc examples) does not wait for compile: it runs on docs-only pull requests too.

### PR vs main optimization

Steps are automatically scoped to where they provide value. No configuration needed - the workflow detects the event type.

| Step | PR | Main | Rationale |
|------|:--:|:----:|-----------|
| Compile | Yes | Yes | Catch merge-induced breakage |
| EUnit / CT | Yes | Yes | Catch merge-induced breakage |
| Audit | Yes | Yes | Advisories can appear anytime |
| SBOM scan | Yes | Yes | Catch vulnerabilities early |
| Documentation (ex_doc, doc examples) | Yes | Yes | A broken doc fails the PR, not main. Runs on docs-only PRs too |
| Format / Xref | Yes | - | Already validated in PR |
| Dialyzer | Yes | - | Already validated in PR |
| Lint / Hank / Sheldon | Yes | - | Already validated in PR |
| ELP Lint / eqWAlize | Yes | - | Already validated in PR |
| Coverage | Yes | - | Already validated in PR |
| Mutation testing | Yes | - | Already PR-only (diff mode) |
| Summary comment | Yes | - | PR context only |
| SBOM artifact upload | - | Yes | Persist for releases |
| Dependency submission | - | Yes | Update GitHub dep graph |

### Required status check

Every run ends in a `CI OK` job that waits for every other job. It fails if any of them failed or was cancelled and passes if they succeeded or were skipped. Require that one check in a branch ruleset instead of the per-job names, which change with `otp-matrix` and shard counts and never report when a job is skipped.

With the caller's job id `ci`, the check is `ci / CI OK`:

```sh
gh api -X POST repos/OWNER/REPO/rulesets --input - <<'JSON'
{
  "name": "Require CI",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "rules": [{
    "type": "required_status_checks",
    "parameters": {
      "strict_required_status_checks_policy": false,
      "required_status_checks": [{ "context": "ci / CI OK", "integration_id": 15368 }]
    }
  }]
}
JSON
```

`15368` is the GitHub Actions app. In the ruleset UI, add the check `ci / CI OK` and pick GitHub Actions as its source. The prefix is the caller's job `name:` if it sets one, else its job id.

### Docs-only pull requests

A pull request that changes only paths matching `skip-paths` (by default `docs/**`, `**.md`, `guides/**`, `LICENSE` and `.gitignore`) skips every job but Documentation, and `CI OK` passes. Documentation still runs, because a docs-only change is where a broken example or link comes in. Pushes and every other event run everything.

Do not filter pull requests with `paths-ignore` in the caller as well: a workflow that never starts never reports `CI OK`, so a required check waits forever. Filtering pushes is fine:

```yaml
on:
  push:
    branches: [main]
    paths-ignore: ['docs/**', '**.md', 'guides/**', 'LICENSE', '.gitignore']
  pull_request:
```

Set `skip-paths` to your own list, or to `''` to run everything on every pull request.

`CI OK` arrived in v2.13.0 and the skip in v2.13.1; on v2.13.0 every pull request runs everything.

### Documentation checks

The Documentation job keeps the docs in step with the code. It runs on pull requests, docs-only ones included, and on main.

- `enable-ex-doc` builds the docs. With `ex-doc-warnings-as-errors` (on by default) a warning fails the job: a reference to a function that was renamed or removed, a missing module, a broken link to an extra.
- `enable-doctest` (on by default) runs every shell session in `-moduledoc` and `-doc` text and in the Markdown docs with `rebar3 proctor doctest`, which uses OTP's `ct_doctest`. An example whose output no longer matches the code fails:

  ````erlang
  -doc """
  Doubles.

  ```erlang
  1> cart:total(2).
  4
  ```
  """.
  ````

  Only code blocks that start at a `1>` prompt run; a block with a whole `-module` is compiled. The job installs proctor (`proctor-plugin-ref`) as a global plugin unless `rebar.config` declares it, and then it needs proctor 0.11.0 or later. `ct_doctest` came with OTP 29; on older OTP the step skips with a notice. Leave out modules or files that need more than the job has with `{proctor, [{doctest_skip, [my_db, "guides/cluster.md"]}]}` in `rebar.config`; `extra-services-compose` and `pre-test-command` run before the examples as they do before the tests.

Neither check reads the prose. Put what a function returns in an example, where the job can check it.

### Semver check

The release workflow cuts the version from the squash-merged pull request title: `fix:` is a patch, `feat:` a minor and `!` a major, at 0.x too. `enable-semver-check` makes a pull request fail when its title plans a smaller bump than its API change needs, so a removed export cannot ship as a `fix:`.

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@v2.14.6
    permissions:
      contents: write
      pull-requests: write
    with:
      enable-semver-check: true
```

The `Semver` job runs [rebar3_semver](https://github.com/Taure/rebar3_semver) on pull requests only. It builds the highest `vX.Y.Z` tag reachable from the pull request, diffs its public API against the pull request's, and runs `rebar3 semver --title "<title>"`. A project with no release tag yet passes. Changes the tool cannot decide are reported and never fail. The job checks out full history to see the tags. Its result counts in `CI OK`, and it is skipped when off or for a docs-only pull request.

The plugin is installed as a rebar3 global plugin, so `rebar.config` needs no change. `semver-plugin-ref` picks the version: an exact Hex version `X.Y.Z` (the default, `0.1.0`), a `vX.Y.Z` tag or any other git ref of Taure/rebar3_semver. Use an exact version, not a requirement such as `~> 0.1`: rebar3 matches a requirement against the cached registry index and can settle on an old release, while an exact version the index lacks makes it fetch the registry entry again. A project whose `rebar.config` declares `rebar3_semver` in `plugins` or `project_plugins` gets its own pin instead. When rebar3 cannot load the plugin, the job fails with an error naming the version it tried. Up to v2.16.2 the default was the git tag `v0.1.0`.

The job reads the title from the API when it runs, not from the event, so after renaming a pull request, re-run the failed `Semver` job. There is no need to add `edited` to `pull_request.types`, which would run the whole pipeline again on every description edit. In a private repository the API call needs `pull-requests: read` on the job that calls `ci.yml`. The `pull-requests: write` that `ci.yml` already asks of every caller, for the summary comment, covers it. If the call fails, the job falls back to the title the run started with and logs a warning. The semver check arrived in v2.14.0, and reads the current title since v2.14.1.

### Step reference

| Step | Default | Input | Requires |
|------|---------|-------|----------|
| Compile | always | - | - |
| Format (`rebar3 fmt --check`) | **on** | `enable-fmt` | `erlfmt` plugin |
| Xref | **on** | `enable-xref` | - |
| Dialyzer | **on** | `enable-dialyzer` | - |
| Lint (`rebar3 lint`) | off | `enable-lint` | `rebar3_lint` plugin |
| Hank (`rebar3 hank`) | off | `enable-hank` | `rebar3_hank` plugin |
| Sheldon (`rebar3 spellcheck`) | off | `enable-sheldon` | `rebar3_sheldon` plugin |
| EUnit | **on** | `enable-eunit` | - |
| Common Test | off | `enable-ct` | - |
| ExDoc | off | `enable-ex-doc` | `rebar3_ex_doc` plugin |
| ExDoc warnings fail | **on** | `ex-doc-warnings-as-errors` | `enable-ex-doc` |
| Doc examples (`rebar3 proctor doctest`) | **on** | `enable-doctest` | OTP 29 (installs `proctor`) |
| Audit | off | `enable-audit` | `rebar3_audit` plugin |
| Semver check (PRs only) | off | `enable-semver-check` | - (installs `rebar3_semver`) |
| Coverage | off | `enable-coverage` | `covertool` plugin + `{cover_enabled, true}` |
| SBOM | off | `enable-sbom` | `rebar3_sbom` plugin |
| SBOM vulnerability scan | off | `enable-sbom-scan` | `rebar3_sbom` plugin + `enable-sbom` |
| Mutation Testing | off | `enable-mutate` | `rebar3_mutate` plugin |
| Dependency Submission | off | separate `dependency-submission.yml` | - (self-contained) |

## PR summary comment

When any reporting feature is active (`enable-coverage`, `enable-audit`, `enable-sbom-scan`, `enable-mutate` or the ELP jobs), `summary.yml` posts a single unified comment on PRs with all results. The comment is updated on re-runs (never duplicated).

It is a separate workflow because it needs `pull-requests: write`, and GitHub rejects a call to `ci.yml` from a read-only caller if any of its jobs requests a write permission, even a disabled one. `ci.yml` exposes each report as an output; pass them on:

```yaml
jobs:
  ci:
    uses: Taure/erlang-ci/.github/workflows/ci.yml@<version>
    permissions:
      contents: read
    with:
      enable-coverage: true
      enable-audit: true

  summary:
    needs: ci
    if: always() && github.event_name == 'pull_request'
    uses: Taure/erlang-ci/.github/workflows/summary.yml@<version>
    permissions:
      contents: read
      pull-requests: write
    with:
      audit-json: ${{ needs.ci.outputs.audit-json }}
      sbom-json: ${{ needs.ci.outputs.sbom-json }}
      ignored-json: ${{ needs.ci.outputs.ignored-json }}
      coverage-json: ${{ needs.ci.outputs.coverage-json }}
      mutate-json: ${{ needs.ci.outputs.mutate-json }}
      elp-lint-json: ${{ needs.ci.outputs.elp-lint-json }}
      elp-eqwalize-json: ${{ needs.ci.outputs.elp-eqwalize-json }}

  dependency-submission:
    if: github.event_name == 'push'
    uses: Taure/erlang-ci/.github/workflows/dependency-submission.yml@<version>
    permissions:
      contents: write
```

`enable-summary` and `enable-dependency-submission` are still accepted by `ci.yml` but have no effect.

### Coverage (`enable-coverage`)

> ### 🟢 Code Coverage — 87.3%
> 1042 of 1193 lines covered.

The badge color reflects coverage level: green (90%+), yellow (70%+), orange (50%+), red (below 50%).

With an `otp-matrix`, the coverdata from every OTP leg is merged, so a line counts as covered if any leg ran it. The same holds for `eunit-shards` and `ct-shards`.

### Security Audit (`enable-audit`)

**Clean scan:**

> ### 🛡️ Security Audit
> No vulnerabilities found in 5 dependencies.

**Vulnerabilities found:**

> ### 🚨 Security Audit — 2 vulnerabilities found
>
> | Severity | Package | Version | Advisory | Fix |
> |:---:|---|---|---|---|
> | 🔴 Critical | **pgo** | `0.14.0` | GHSA-xxxx (CVE-2025-0001) | Upgrade to `0.15.0` |
> | 🟡 Medium | **cowlib** | `2.12.0` | GHSA-yyyy | No fix available |

Each vulnerability includes an expandable details section with the full description and vulnerable version range.

The `audit-level` input controls the minimum severity that causes the job to fail (default: `low` - all vulnerabilities fail the build). Set to `high` or `critical` to allow lower-severity issues to pass.

The `audit-ignores` input lists GHSA IDs to skip. Use it sparingly, only for advisories that have no upstream patch and that genuinely do not apply to your code (e.g. a vulnerable function your project never calls). Each entry should be documented in `SECURITY.md` or an audit report with the justification.

```yaml
with:
  enable-audit: true
  audit-ignores: 'GHSA-g2wm-735q-3f56 GHSA-xxxx-yyyy-zzzz'
```

`audit-otp` also checks the OTP applications the project runs on (erts, ssl, inets and so on) against the erlang/otp security advisories, which Dependabot does not see. It audits the OTP this job installs, so it is only meaningful when that is the OTP you ship. When you ship a different one, for example the OTP in your Docker image, set `audit-otp-version` to that exact release (`29.1.3`, not `29`): rebar3_audit looks its application versions up in erlang/otp's `otp_versions.table`, so it need not be installed. An unknown release, or a table that cannot be fetched, fails the job. `audit-reachability` rules out findings whose vulnerable code nothing in the project references; they stay in the summary, marked not reachable, and do not fail the job. `audit-provenance` checks each Hex dependency's build attestation against the checksum in `rebar.lock`, see [Hex provenance](releases.md#hex-provenance).

`audit-provenance` fails the job when the installed rebar3_audit is older than 0.6, and `audit-otp-version` when it is older than 0.8. Pin `{rebar3_audit, "~> 0.8"}` in `rebar.config`: a loose or missing version is resolved against the Hex index the build cache restores, which can still list only older releases.

```yaml
with:
  enable-audit: true
  audit-otp: true
  audit-reachability: true
  audit-provenance: true
```

### SBOM Scan (`enable-sbom-scan`)

**Clean scan:**

> ### 📦 SBOM Scan
> No vulnerabilities found.

**Vulnerabilities found:**

> ### 📦 SBOM Scan — 1 vulnerability found
>
> | Severity | Package | Version | Vulnerability | Fix |
> |:---:|---|---|---|---|
> | 🔴 Critical | **pgo** | `0.14.0` | CVE-2025-9999 | Upgrade to `0.15.0` |

SBOM scan uses [Trivy](https://github.com/aquasecurity/trivy) against a CycloneDX SBOM generated by `rebar3 sbom`. The `trivy-action` is pinned by SHA to mitigate supply chain attacks (see [trivy-action incident, March 2026](https://github.com/aquasecurity/trivy/discussions/10425)). The build fails on `high` or `critical` severity vulnerabilities. Duplicate matches (same CVE + package from multiple data sources) are deduplicated automatically.

When both audit and SBOM scan are enabled, both sections appear in the same PR comment separated by a divider.

### Mutation Testing (`enable-mutate`)

**All mutants caught:**

> ### 🟢 Mutation Testing — 100%
> 12 mutants tested. 12 killed.

**Some mutants survived:**

> ### 🟡 Mutation Testing — 75.0%
> 20 mutants tested. 15 killed, 4 survived, 1 timed out.

**No mutable lines changed (diff mode):**

> ### ⚪ Mutation Testing — no changed lines
> Nothing to mutate.

The badge color reflects mutation score: green (80%+), yellow (60%+), orange (40%+), red (below 40%).

On PRs, only code changed in the PR is mutated (`--diff`). Set `mutate-min-score` to enforce a quality gate - the job fails if the score drops below the threshold.
