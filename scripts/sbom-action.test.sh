#!/usr/bin/env bash
# Runs the sbom action's scan-extract step against the reports Trivy leaves
# behind. A fatal Trivy error writes no report, and that used to pass as a
# clean scan.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

python3 - "$ROOT/sbom/action.yml" "$ROOT/scripts/sbom-to-json.py" <<'PY'
import json
import os
import subprocess
import sys
import tempfile

import yaml

all_steps = yaml.safe_load(open(sys.argv[1]))["runs"]["steps"]
steps = {s["id"]: s for s in all_steps if "id" in s}
generate = next(s for s in all_steps if s["name"] == "Generate SBOM")["run"]
passed = failed = 0


def check(name, ok):
    global passed, failed
    if ok:
        passed += 1
        print("  PASS: %s" % name)
    else:
        failed += 1
        print("  FAIL: %s" % name)


def vuln(vid):
    return {"VulnerabilityID": vid, "Severity": "HIGH", "PkgName": "hackney", "InstalledVersion": "1.15.0"}


def run(report=None, ignore=None):
    with tempfile.TemporaryDirectory() as temp:
        if report is not None:
            with open(os.path.join(temp, "trivy-results.json"), "w") as handle:
                handle.write(report if isinstance(report, str) else json.dumps(report))
        if ignore:
            with open(os.path.join(temp, ".trivyignore"), "w") as handle:
                handle.write(ignore)
        out = os.path.join(temp, "out")
        open(out, "w").close()
        result = subprocess.run(["bash", "-eo", "pipefail", "-c", steps["scan-extract"]["run"]],
                                cwd=temp, env=dict(os.environ, GITHUB_OUTPUT=out),
                                capture_output=True, text=True)
        count = [l.split("=", 1)[1] for l in open(out).read().splitlines() if l.startswith("new-count=")]
        return result.returncode, (count[0] if count else None)


check("the scan reads the JSON SBOM", steps["trivy"]["with"]["scan-ref"] == "bom.json")
check("the JSON SBOM is generated from bom.xml", "sbom-to-json.py\" bom.xml bom.json" in generate)

XML = """<?xml version="1.0" encoding="utf-8"?>
<bom xmlns="http://cyclonedx.org/schema/bom/1.6" version="1">
  <metadata><component type="application" bom-ref="ref_app"><name>app</name><version>0.1.0</version></component></metadata>
  <components>
    <component type="application" bom-ref="ref_component_hackney">
      <name>hackney</name><version>1.15.0</version><purl>pkg:hex/hackney@1.15.0</purl>
      <components><component type="library"><name>idna</name><version>6.0.0</version><purl>pkg:hex/idna@6.0.0</purl></component></components>
    </component>
  </components>
</bom>
"""


def convert(xml):
    with tempfile.TemporaryDirectory() as temp:
        source, dest = os.path.join(temp, "bom.xml"), os.path.join(temp, "bom.json")
        open(source, "w").write(xml)
        result = subprocess.run([sys.executable, "-I", sys.argv[2], source, dest], capture_output=True, text=True)
        return result.returncode, (json.load(open(dest)) if result.returncode == 0 else None)


rc, bom = convert(XML)
check("the converter writes CycloneDX JSON", rc == 0 and bom["bomFormat"] == "CycloneDX" and bom["specVersion"] == "1.6")
check("the converter keeps every component with a purl, nested ones too",
      rc == 0 and [c["purl"] for c in bom["components"]] == ["pkg:hex/hackney@1.15.0", "pkg:hex/idna@6.0.0"])
check("the converter keeps name, version and bom-ref",
      rc == 0 and bom["components"][0] == {"type": "application", "bom-ref": "ref_component_hackney", "name": "hackney",
                                            "version": "1.15.0", "purl": "pkg:hex/hackney@1.15.0"})
check("the converter rejects a file that is not a bom", convert("<project/>")[0] != 0)
check("no report (Trivy fatal error) fails", run()[0] == 1)
check("an unparseable report fails", run("FATAL scan error")[0] == 1)
check("a clean report passes with no findings", run({"SchemaVersion": 2, "Results": [{"Target": "bom.json"}]}) == (0, "0"))
check("a finding is counted", run({"SchemaVersion": 2, "Results": [{"Vulnerabilities": [vuln("CVE-1")]}]}) == (0, "1"))
check("an ignored finding is not counted",
      run({"SchemaVersion": 2, "Results": [{"Vulnerabilities": [vuln("CVE-1"), vuln("CVE-2")]}]}, "CVE-1 # otp\n") == (0, "1"))

print("\n%d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
PY
