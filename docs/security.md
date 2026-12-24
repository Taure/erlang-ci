# Security

How erlang-ci is pinned and released, and what its publishing workflows are allowed to do.

All release tags are immutable (protected by repository rulesets). Pin to exact semver versions (e.g. `@v2.0.0`). Floating major tags (`@v1`, `@v2`) are not used, and the reusable CI workflow pins its own composite actions and the scripts it checks out to the latest release, never to `main`. A change to a composite action reaches the reusable workflow in the release after that pin is raised.

## Supply chain

- All `v*` release tags are **immutable** - protected by repository rulesets that prevent deletion and force-push
- No floating major tags (`@v1`, `@v2`) - pin to exact semver versions
- All third-party action references are SHA-pinned
- `hex-publish.yml` takes no secrets, restores no cache and requests `contents: read` and `id-token: write` only
- `hex-provenance.yml` takes no secrets, restores no cache, requests `contents: read`, `id-token: write` and `attestations: write` only, and signs nothing it did not rebuild byte for byte
- Workflows are scanned by [zizmor](https://docs.zizmor.sh/) and [actionlint](https://github.com/rhysd/actionlint) on every PR
