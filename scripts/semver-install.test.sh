#!/usr/bin/env bash
# Runs ci.yml's "Install rebar3_semver" step in a scratch HOME and checks the
# global plugin config it writes for each kind of semver-plugin-ref. Needs erl.
# With rebar3 on PATH it also installs the default from hex.pm, through a
# registry index that predates the version, and loads it.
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
jobs = workflow["jobs"]
default = workflow[True]["workflow_call"]["inputs"]["semver-plugin-ref"]["default"]
script = next(s for s in jobs["semver"]["steps"] if s.get("name") == "Install rebar3_semver")["run"]
passed = failed = 0

GIT = '{git, "https://github.com/Taure/rebar3_semver.git", '


def check(name, ok):
    global passed, failed
    if ok:
        passed += 1
        print("  PASS: %s" % name)
    else:
        failed += 1
        print("  FAIL: %s" % name)


def run(ref, rebar_config="{erl_opts, [debug_info]}.\n", then=None):
    with tempfile.TemporaryDirectory() as temp:
        home = os.path.join(temp, "home")
        runner_temp = os.path.join(temp, "runner")
        project = os.path.join(temp, "project")
        stale = os.path.join(home, ".cache", "rebar3", "plugins", "rebar3_semver")
        for d in (stale, runner_temp, project):
            os.makedirs(d)
        open(os.path.join(project, "rebar.config"), "w").write(rebar_config)
        github_env = os.path.join(temp, "github_env")
        open(github_env, "w").close()
        env = dict(os.environ, HOME=home, RUNNER_TEMP=runner_temp, GITHUB_ENV=github_env, PLUGIN_REF=ref)
        result = subprocess.run(["bash", "-eo", "pipefail", "-c", script], cwd=project, env=env, capture_output=True, text=True)
        config = os.path.join(runner_temp, "rebar3-semver", ".config", "rebar3", "rebar.config")
        if then:
            exported = dict(line.split("=", 1) for line in open(github_env).read().splitlines())
            then(dict(env, **exported), project)
        return {
            "code": result.returncode,
            "out": result.stdout,
            "config": open(config).read().strip() if os.path.exists(config) else None,
            "env": open(github_env).read().splitlines(),
            "stale_kept": os.path.exists(stale),
            "runner_temp": runner_temp,
            "home": home,
        }


print("=== semver install step ===")
r = run("v0.1.0")
check("a vX.Y.Z ref pins a git tag", r["config"] == "{plugins, [{rebar3_semver, " + GIT + '{tag, "v0.1.0"}}}]}.')
check("the global config dir is exported", "REBAR_GLOBAL_CONFIG_DIR=%s/rebar3-semver" % r["runner_temp"] in r["env"])
check("the cache dir stays the restored one", "REBAR_CACHE_DIR=%s/.cache/rebar3" % r["home"] in r["env"])
check("a cached copy of the plugin is dropped", r["code"] == 0 and not r["stale_kept"])

r = run("8ab3c27")
check("a commit is a git ref", r["config"] == "{plugins, [{rebar3_semver, " + GIT + '{ref, "8ab3c27"}}}]}.')

r = run("feat/x")
check("a branch is a git ref", r["config"] == "{plugins, [{rebar3_semver, " + GIT + '{ref, "feat/x"}}}]}.')

r = run("0.2.0")
check("an X.Y.Z ref is an exact Hex version", r["config"] == '{plugins, [{rebar3_semver, "0.2.0"}]}.')

r = run('v1"}]}. evil')
check("a ref that is not a git ref fails", r["code"] == 1 and r["config"] is None and r["env"] == [])

for declared in [
    "{project_plugins, [rebar3_semver]}.",
    '{project_plugins, [{rebar3_semver, "0.2.0"}]}.',
    "{project_plugins, [erlfmt,\n    rebar3_semver,\n    covertool]}.",
]:
    r = run("v0.1.0", declared)
    check("a project that declares the plugin keeps its pin: %r" % declared, r["code"] == 0 and r["config"] is None and r["env"] == [])

r = run("v0.1.0", '{source_url, <<"https://github.com/Taure/rebar3_semver">>}.\n{eunit_tests, [{application, rebar3_semver}]}.')
check("a mention that is not a plugin entry still installs", r["config"] is not None)

r = run("v0.1.0", "{profiles, [{test, [{project_plugins, [rebar3_semver]}]}]}.")
check("a plugin in a profile does not count", r["config"] is not None)

r = run("v0.1.0", "not erlang")
check("an unreadable rebar.config still installs", r["config"] is not None)

r = run(default)
check("the default installs an exact Hex version", r["config"] == '{plugins, [{rebar3_semver, "%s"}]}.' % default)

# Rewrites every rebar3_semver entry in the registry index to 0.0.1, as if the
# index was cached before the default was published.
STALE = """
{ok, T} = ets:file2tab(os:getenv("INDEX")),
Old = [P || P <- ets:tab2list(T), element(1, P) =:= package,
            element(1, element(2, P)) =:= <<"rebar3_semver">>],
[begin
     {Name, _, Repo} = element(2, P),
     ets:delete(T, element(2, P)),
     ets:insert(T, setelement(2, P, {Name, {{0, 0, 1}, {[], []}}, Repo}))
 end || P <- Old],
ok = ets:tab2file(T, os:getenv("INDEX")),
io:put_chars(integer_to_list(length(Old))),
halt().
"""


def load_through_stale_index(env, project):
    cache = env["REBAR_CACHE_DIR"]
    loads = lambda: subprocess.run(["rebar3", "help", "semver"], cwd=project, env=env, capture_output=True, text=True)
    first = loads()
    check("rebar3 fetches the default from hex.pm and loads it", first.returncode == 0)
    staled = subprocess.run(
        ["erl", "-noshell", "-eval", STALE], env=dict(env, INDEX=os.path.join(cache, "hex", "packages.idx")), capture_output=True, text=True
    )
    check("the registry index is made stale", staled.returncode == 0 and staled.stdout.strip() not in ("", "0"))
    shutil.rmtree(os.path.join(cache, "plugins"), ignore_errors=True)
    shutil.rmtree(os.path.join(cache, "hex", "hexpm", "packages"), ignore_errors=True)
    second = loads()
    check("rebar3 refetches a version the cached registry index lacks", second.returncode == 0)
    if second.returncode != 0:
        print(second.stdout + second.stderr)


if shutil.which("rebar3"):
    print("\n=== default from hex.pm with real rebar3 ===")
    run(default, then=load_through_stale_index)
else:
    print("  SKIP: rebar3 is not on PATH, so the default is not fetched from hex.pm")

print("\n%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
PY
