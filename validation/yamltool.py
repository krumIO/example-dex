#!/usr/bin/env python3
"""YAML helpers for validate.sh. Needs PyYAML.

  yamltool.py dex-config <rendered.yaml>            print config.yaml from the chart's Secret
  yamltool.py epinio-dex-config <rendered.yaml>     print config.yaml from Epinio's dex-config Secret
  yamltool.py localize <config.yaml> [old=new ...]  rewrite URLs, force memory storage
  yamltool.py check-pod <rendered.yaml> <deployment> [restricted]
                                                    check digest pin and, with `restricted`,
                                                    the Pod Security restricted fields
  yamltool.py host-aliases <rendered.yaml> <deployment> <hostname>
  yamltool.py configmap-has <rendered.yaml> <name> <key> <substring>
  yamltool.py prepend-resource <kustomization.yaml> <file>
"""

import base64
import sys

import yaml


def docs(path):
    with open(path) as f:
        return [d for d in yaml.safe_load_all(f) if d]


def find(path, kind, name=None):
    for d in docs(path):
        if d.get("kind") == kind and (name is None or d["metadata"]["name"] == name):
            return d
    sys.exit(f"{kind} {name or ''} not found in {path}")


def main():
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "dex-config":
        secret = find(args[0], "Secret")
        sys.stdout.write(base64.b64decode(secret["data"]["config.yaml"]).decode())
    elif cmd == "epinio-dex-config":
        secret = find(args[0], "Secret", "dex-config")
        sys.stdout.write(secret["stringData"]["config.yaml"])
    elif cmd == "localize":
        with open(args[0]) as f:
            text = f.read()
        for pair in args[1:]:
            old, new = pair.split("=", 1)
            text = text.replace(old, new)
        config = yaml.safe_load(text)
        config["storage"] = {"type": "memory"}
        sys.stdout.write(yaml.safe_dump(config, sort_keys=False))
    elif cmd == "check-pod":
        dep = find(args[0], "Deployment", args[1])
        spec = dep["spec"]["template"]["spec"]
        problems = []
        for c in spec["containers"]:
            if "@sha256:" not in c["image"]:
                problems.append(f"{c['name']}: image not pinned by digest ({c['image']})")
        if len(args) > 2 and args[2] == "restricted":
            pod = spec.get("securityContext") or {}
            if pod.get("runAsNonRoot") is not True:
                problems.append("pod: runAsNonRoot is not true")
            if (pod.get("seccompProfile") or {}).get("type") != "RuntimeDefault":
                problems.append("pod: seccompProfile is not RuntimeDefault")
            for c in spec["containers"]:
                sc = c.get("securityContext") or {}
                if sc.get("allowPrivilegeEscalation") is not False:
                    problems.append(f"{c['name']}: allowPrivilegeEscalation is not false")
                if (sc.get("capabilities") or {}).get("drop") != ["ALL"]:
                    problems.append(f"{c['name']}: capabilities.drop is not [ALL]")
            for v in spec.get("volumes") or []:
                allowed = {"name", "configMap", "secret", "emptyDir", "projected",
                           "persistentVolumeClaim", "downwardAPI", "ephemeral", "csi"}
                if set(v) - allowed:
                    problems.append(f"volume {v['name']}: type not allowed by restricted")
        if problems:
            sys.exit("; ".join(problems))
    elif cmd == "host-aliases":
        dep = find(args[0], "Deployment", args[1])
        aliases = dep["spec"]["template"]["spec"].get("hostAliases") or []
        if not any(args[2] in a.get("hostnames", []) for a in aliases):
            sys.exit(f"no hostAliases entry for {args[2]} on {args[1]}")
    elif cmd == "configmap-has":
        cm = find(args[0], "ConfigMap", args[1])
        if args[3] not in cm["data"].get(args[2], ""):
            sys.exit(f"{args[1]}.{args[2]} does not contain {args[3]!r}")
    elif cmd == "prepend-resource":
        with open(args[0]) as f:
            k = yaml.safe_load(f)
        k["resources"] = [args[1]] + [r for r in k.get("resources", []) if r != args[1]]
        with open(args[0], "w") as f:
            yaml.safe_dump(k, f, sort_keys=False)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
