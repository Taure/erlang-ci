"""Converts a CycloneDX XML SBOM to the CycloneDX JSON Trivy can scan.

Trivy cannot decode CycloneDX XML, and rebar3_sbom from Hex writes only XML.
Trivy matches on purl, so each component keeps type, name, version and purl.
"""
import json
import sys
import xml.etree.ElementTree as ET


def local(tag):
    return tag.rsplit("}", 1)[-1]


def child_text(element, name):
    for child in element:
        if local(child.tag) == name:
            return (child.text or "").strip()
    return ""


def components(root):
    for element in root.iter():
        if local(element.tag) != "component":
            continue
        purl = child_text(element, "purl")
        if not purl:
            continue
        yield {
            "type": element.get("type", "library"),
            "bom-ref": element.get("bom-ref") or purl,
            "name": child_text(element, "name"),
            "version": child_text(element, "version"),
            "purl": purl,
        }


def convert(source):
    root = ET.parse(source).getroot()
    if local(root.tag) != "bom":
        raise SystemExit("%s is not a CycloneDX bom" % source)
    namespace = root.tag[1:].split("}", 1)[0] if root.tag.startswith("{") else ""
    spec = namespace.rsplit("/", 1)[-1] if namespace.startswith("http://cyclonedx.org/schema/bom/") else "1.4"
    return {"bomFormat": "CycloneDX", "specVersion": spec, "version": 1, "components": list(components(root))}


if __name__ == "__main__":
    json.dump(convert(sys.argv[1]), open(sys.argv[2], "w"), indent=2)
