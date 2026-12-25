#!/usr/bin/env bash
# Runs the shell steps of ci.yml's docs job in a scratch directory: the
# ex_doc warnings check against a fake rebar3, the OTP check against a fake
# erl, and the proctor install against the real erl. Needs erl.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

python3 - "$ROOT/.github/workflows/ci.yml" <<'PY'
import os
import shutil
import subprocess
import sys
import tempfile

import yaml

workflow = yaml.safe_load(open(sys.argv[1]))
inputs = workflow[True]["workflow_call"]["inputs"]
job = workflow["jobs"]["docs"]
passed = failed = 0


def check(name, ok):
    global passed, failed
    if ok:
        passed += 1
        print("  PASS: %s" % name)
    else:
        failed += 1
        print("  FAIL: %s" % name)


def step(name):
    return next(s for s in job["steps"] if s.get("name") == name)


def run(script, env=None, fakes=None, rebar_config="{erl_opts, [debug_info]}.\n"):
    with tempfile.TemporaryDirectory() as temp:
        home = os.path.join(temp, "home")
        runner_temp = os.path.join(temp, "runner")
        project = os.path.join(temp, "project")
        bin_dir = os.path.join(temp, "bin")
        stale = os.path.join(home, ".cache", "rebar3", "plugins", "proctor")
        for d in (stale, runner_temp, project, bin_dir):
            os.makedirs(d)
        open(os.path.join(project, "rebar.config"), "w").write(rebar_config)
        for name, body in (fakes or {}).items():
            path = os.path.join(bin_dir, name)
            open(path, "w").write("#!/bin/sh\n" + body)
            os.chmod(path, 0o755)
        github_env = os.path.join(temp, "github_env")
        github_output = os.path.join(temp, "github_output")
        open(github_env, "w").close()
        open(github_output, "w").close()
        full_env = dict(
            os.environ,
            PATH=bin_dir + os.pathsep + os.environ["PATH"],
            HOME=home,
            RUNNER_TEMP=runner_temp,
            GITHUB_ENV=github_env,
            GITHUB_OUTPUT=github_output,
            **(env or {}),
        )
        result = subprocess.run(["bash", "-e", "-c", script], cwd=project, env=full_env, capture_output=True, text=True)
        config = os.path.join(runner_temp, "rebar3-proctor", ".config", "rebar3", "rebar.config")
        return {
            "code": result.returncode,
            "out": result.stdout,
            "config": open(config).read().strip() if os.path.exists(config) else None,
            "env": open(github_env).read().splitlines(),
            "output": open(github_output).read().splitlines(),
            "stale_kept": os.path.exists(stale),
            "runner_temp": runner_temp,
            "home": home,
        }


print("=== docs job: inputs ===")
check("ex-doc-warnings-as-errors defaults to true", inputs["ex-doc-warnings-as-errors"]["default"] is True)
check("enable-doctest defaults to true", inputs["enable-doctest"]["default"] is True)
check("proctor-plugin-ref defaults to a Hex version that reads past inline HTML", inputs["proctor-plugin-ref"]["default"] == "0.11.4")

check("the job runs under a UTF-8 locale", job.get("env", {}).get("LC_ALL") == "C.UTF-8" and job["env"].get("LANG") == "C.UTF-8")

print("=== docs job: ex_doc ===")
ex_doc = step("ex_doc")["run"]
WARN = 'echo "warning: documentation references function \\"m:gone/1\\" but it is undefined or private"\n'
r = run(ex_doc, {"STRICT": "true"}, {"rebar3": WARN})
check("a warning fails the step when strict", r["code"] == 1 and "m:gone/1" in r["out"])
r = run(ex_doc, {"STRICT": "false"}, {"rebar3": WARN})
check("a warning passes when not strict", r["code"] == 0)
r = run(ex_doc, {"STRICT": "true"}, {"rebar3": 'echo "===> Running ex_doc for app"\n'})
check("a clean build passes", r["code"] == 0)
r = run(ex_doc, {"STRICT": "false"}, {"rebar3": 'echo "boom"\nexit 3\n'})
check("a failing rebar3 fails the step through the pipe", r["code"] != 0)

print("=== docs job: OTP check ===")
otp = step("Check OTP for ct_doctest")["run"]
for release, runs in [("28", False), ("29", True), ("30", True)]:
    r = run(otp, fakes={"erl": "printf %s\n" % release})
    check("OTP %s %s the examples" % (release, "runs" if runs else "skips"), r["code"] == 0 and (("run=true" in r["output"]) == runs))

print("=== docs job: install proctor ===")
install = step("Install proctor")["run"]
GIT = '{git, "https://github.com/Taure/proctor.git", '
r = run(install, {"PLUGIN_REF": "0.11.0"})
check("an X.Y.Z ref is an exact Hex version", r["config"] == '{plugins, [{proctor, "0.11.0"}]}.')
check("the global config dir is exported", "REBAR_GLOBAL_CONFIG_DIR=%s/rebar3-proctor" % r["runner_temp"] in r["env"])
check("the cache dir stays the restored one", "REBAR_CACHE_DIR=%s/.cache/rebar3" % r["home"] in r["env"])
check("a cached copy of the plugin is dropped", r["code"] == 0 and not r["stale_kept"])
r = run(install, {"PLUGIN_REF": "v0.11.0"})
check("a vX.Y.Z ref pins a git tag", r["config"] == "{plugins, [{proctor, " + GIT + '{tag, "v0.11.0"}}}]}.')
r = run(install, {"PLUGIN_REF": "feat/x"})
check("a branch is a git ref", r["config"] == "{plugins, [{proctor, " + GIT + '{ref, "feat/x"}}}]}.')
r = run(install, {"PLUGIN_REF": 'v1"}]}. evil'})
check("a ref that is not a git ref fails", r["code"] == 1 and r["config"] is None and r["env"] == [])
for declared in ["{project_plugins, [proctor]}.", '{project_plugins, [erlfmt, {proctor, "0.11.0"}]}.']:
    r = run(install, {"PLUGIN_REF": "0.11.0"}, rebar_config=declared)
    check("a project that declares proctor keeps its pin: %r" % declared, r["code"] == 0 and r["config"] is None and r["env"] == [])
r = run(install, {"PLUGIN_REF": "0.11.0"}, rebar_config="{profiles, [{test, [{deps, [proctor]}]}]}.")
check("proctor as a test dependency still installs the plugin", r["config"] is not None)

print("\n%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
PY
