#!/usr/bin/env python
# AI-Author: Codex (OpenAI model not exposed by runtime)

"""Remove runtime-only Kubernetes fields from one or more oc JSON documents."""

import argparse
import json
import sys


RUNTIME_METADATA = {
    "creationTimestamp",
    "deletionGracePeriodSeconds",
    "deletionTimestamp",
    "generation",
    "managedFields",
    "resourceVersion",
    "selfLink",
    "uid",
}

SERVICE_RUNTIME_FIELDS = {
    "clusterIP",
    "clusterIPs",
    "healthCheckNodePort",
    "ipFamilies",
    "ipFamilyPolicy",
    "internalTrafficPolicy",
    "sessionAffinity",
}


def decode_stream(text):
    decoder = json.JSONDecoder()
    offset = 0
    while offset < len(text):
        while offset < len(text) and text[offset].isspace():
            offset += 1
        if offset >= len(text):
            break
        value, offset = decoder.raw_decode(text, offset)
        yield value


def flatten(value):
    if isinstance(value, dict) and value.get("kind") == "List":
        yield from value.get("items", [])
    elif isinstance(value, dict):
        yield value


def sanitize(item, portable):
    if item.get("kind") == "Secret":
        raise ValueError("Secret objects are not accepted by the sanitized backup")

    item = json.loads(json.dumps(item))
    item.pop("status", None)

    metadata = item.setdefault("metadata", {})
    for field in RUNTIME_METADATA:
        metadata.pop(field, None)
    annotations = metadata.get("annotations") or {}
    annotations.pop("kubectl.kubernetes.io/last-applied-configuration", None)
    if annotations:
        metadata["annotations"] = annotations
    else:
        metadata.pop("annotations", None)

    spec = item.get("spec")
    if item.get("kind") == "Service" and isinstance(spec, dict):
        for field in SERVICE_RUNTIME_FIELDS:
            spec.pop(field, None)
    if item.get("kind") == "Namespace" and isinstance(spec, dict):
        spec.pop("finalizers", None)
    if portable and item.get("kind") == "Route" and isinstance(spec, dict):
        spec.pop("host", None)

    return item


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--portable",
        action="store_true",
        help="also remove cluster-assigned Route hosts",
    )
    args = parser.parse_args()

    values = list(decode_stream(sys.stdin.read()))
    items = []
    for value in values:
        for item in flatten(value):
            items.append(sanitize(item, args.portable))

    json.dump(
        {"apiVersion": "v1", "kind": "List", "items": items},
        sys.stdout,
        indent=2,
        ensure_ascii=False,
    )
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
