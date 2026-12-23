#!/usr/bin/env bash
# Checks on hex-provenance.yml: the permissions it requests, and that it signs
# nothing unless the rebuilt tarball is byte-identical to the Hex release.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

python3 - "$ROOT/.github/workflows" <<'PY'
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile

import yaml

root = sys.argv[1]
passed = failed = 0


def check(name, ok):
    global passed, failed
    if ok:
        passed += 1
        print("  PASS: %s" % name)
    else:
        failed += 1
        print("  FAIL: %s" % name)


with open("%s/hex-provenance.yml" % root) as handle:
    text = handle.read()
workflow = yaml.safe_load(text)
# PyYAML reads the bare key `on` as the boolean True.
call = workflow.get("on", workflow.get(True))["workflow_call"]
jobs = workflow["jobs"]
steps = [s for job in jobs.values() for s in job.get("steps", [])]

print("=== hex-provenance.yml ===")
check("workflow-level permissions are empty", workflow.get("permissions") == {})
check("one job", list(jobs) == ["hex-provenance"])
job = jobs["hex-provenance"]
check(
    "job requests contents: read, id-token: write and attestations: write only",
    job.get("permissions") == {"contents": "read", "id-token": "write", "attestations": "write"},
)
check("job runs in no environment", "environment" not in job)
check("no secrets declared", "secrets" not in call)
check("no secrets referenced", "secrets." not in text)
check("only tag is required", [k for k, v in call["inputs"].items() if v.get("required")] == ["tag"])
check("outputs digest and attestation-url", set(call.get("outputs", {})) == {"digest", "attestation-url"})

uses = [s["uses"] for s in steps if "uses" in s]
check("actions are pinned by commit SHA", all(re.search(r"@[0-9a-f]{40}$", u) for u in uses))
check("no cache is restored", not any(u.startswith("actions/cache") for u in uses))
check("no Taure/erlang-ci action", not any(u.startswith("Taure/erlang-ci") for u in uses))
check("no expression inside run scripts", not any("${{" in s.get("run", "") for s in steps))

checkout = [s for s in steps if s.get("uses", "").startswith("actions/checkout@")]
check("one checkout", len(checkout) == 1)
options = checkout[0].get("with", {}) if checkout else {}
check("checkout takes the tag", options.get("ref") == "refs/tags/${{ inputs.tag }}")
check("checkout fetches all tags", options.get("fetch-depth") == 0)
check("checkout does not persist credentials", options.get("persist-credentials") is False)

names = [s.get("name") or s.get("uses", "").split("@")[0] for s in steps]
check("trigger guard runs first", names[0] == "Check trigger and tag")
attest = [i for i, s in enumerate(steps) if s.get("uses", "").startswith("actions/attest-build-provenance@")]
check("one attest step", len(attest) == 1)
build_index = names.index("Rebuild the tarball and compare it with Hex")
check(
    "preflight, rebuild, attest run in that order",
    names.index("Preflight") < build_index < (attest[0] if attest else -1),
)
check(
    "attests the rebuilt tarball",
    attest and steps[attest[0]].get("with") == {"subject-path": "${{ steps.build.outputs.tarball }}"},
)


def run(script, env=None, cwd=None):
    full = dict(os.environ, **(env or {}))
    return subprocess.run(["bash", "-eo", "pipefail", "-c", script], env=full, cwd=cwd, capture_output=True, text=True)


guard = steps[0]["run"]


def guard_ok(event, tag="v1.2.3"):
    return run(guard, {"EVENT_NAME": event, "TAG": tag}).returncode == 0


check("push is allowed", guard_ok("push"))
check("workflow_dispatch is allowed", guard_ok("workflow_dispatch"))
check("pull_request is refused", not guard_ok("pull_request"))
check("pull_request_target is refused", not guard_ok("pull_request_target"))
check("workflow_run is refused", not guard_ok("workflow_run"))
check("a tag without v is refused", not guard_ok("push", "1.2.3"))
check("a pre-release tag is refused", not guard_ok("push", "v1.2.3-rc.1"))

preflight = next(s for s in steps if s.get("name") == "Preflight")["run"]
lines = preflight.splitlines()
start = next(i for i, line in enumerate(lines) if line.strip().startswith("PUBLISHED_FROM="))
end = next(i for i in range(start, len(lines)) if lines[i].strip() == "fi")
origin_check = "\n".join(['fail() { echo "FAIL: $1"; exit 1; }'] + lines[start : end + 1])


def origin_ok(release):
    with tempfile.TemporaryDirectory() as temp:
        path = os.path.join(temp, "release.json")
        with open(path, "w") as handle:
            json.dump(release, handle)
        script = 'RELEASE="%s"\n%s' % (path, origin_check)
        return run(script, {"GITHUB_REPOSITORY": "Taure/pkg"}).returncode == 0


check("a release published from this repository passes", origin_ok({"oidc_claims": {"repository": "Taure/pkg"}}))
check("a release published from another repository fails", not origin_ok({"oidc_claims": {"repository": "evil/pkg"}}))
check("a release published with an API key passes", origin_ok({"oidc_claims": None}))

build = steps[build_index]["run"]
TARBALL = b"package bytes"
DIGEST = hashlib.sha256(TARBALL).hexdigest()


def rebuild(checksum, app_arg="", write=True):
    # Runs the rebuild step against a stubbed rebar3 that writes a fixed tarball.
    with tempfile.TemporaryDirectory() as project:
        stub = "\n".join(
            [
                'rebar3() { echo "ARGS: $*";',
                '  mkdir -p "_build/default/lib/$APP/hex";',
                "  %s" % ('printf "package bytes" > "_build/default/lib/$APP/hex/$PKG-$VSN.tar";' if write else ":;"),
                "}",
            ]
        )
        output = os.path.join(project, "github-output")
        env = {
            "PKG": "pkg",
            "VSN": "1.2.3",
            "APP": "pkg",
            "APP_ARG": app_arg,
            "CHECKSUM": checksum,
            "TAG": "v1.2.3",
            "GITHUB_OUTPUT": output,
        }
        result = run(stub + "\n" + build, env, cwd=project)
        out = open(output).read() if os.path.exists(output) else ""
        return result.returncode, result.stdout, out


code, stdout, out = rebuild(DIGEST)
check("a matching tarball passes", code == 0)
check("a matching tarball sets its digest", "digest=%s\n" % DIGEST in out)
check("a matching tarball sets its path", "tarball=_build/default/lib/pkg/hex/pkg-1.2.3.tar\n" in out)
check("builds the package only", "ARGS: hex build package\n" in stdout)
code, stdout, out = rebuild("0" * 64)
check("a different tarball fails", code == 1 and "Nothing is attested" in stdout)
check("a different tarball sets no outputs", out == "")
code, stdout, out = rebuild(DIGEST, write=False)
check("a missing tarball fails", code == 1 and "wrote no" in stdout)
code, stdout, out = rebuild(DIGEST, app_arg="pkg")
check("several apps build with --app", code == 0 and "ARGS: hex build package --app pkg\n" in stdout)

print()
print("%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
PY
