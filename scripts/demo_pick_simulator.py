#!/usr/bin/env python3
"""Prints the UDID of the simulator used for the demo video.

DEMO_DEVICE (a name such as "iPhone 18 Pro", or a UDID) wins; otherwise the
newest available iPhone, preferring the plain "Pro" model (Pro Max is larger
and makes bigger files)."""
import json
import os
import re
import subprocess
import sys

wanted = os.environ.get("DEMO_DEVICE", "").strip()
data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))
phones = []
for runtime, devices in data["devices"].items():
    if "iOS" not in runtime:
        continue
    version = tuple(int(x) for x in re.findall(r"\d+", runtime.split("iOS")[-1]))
    for device in devices:
        if device["name"].startswith("iPhone"):
            phones.append((version, device))

if wanted:
    for _, device in phones:
        if wanted in (device["name"], device["udid"]):
            print(device["udid"])
            sys.exit(0)
    sys.exit(f"No available simulator named {wanted!r}.")


def rank(item):
    version, device = item
    name = device["name"]
    numbers = [int(n) for n in re.findall(r"\d+", name)]
    generation = numbers[0] if numbers else 0
    flavour = 3 if name.endswith(" Pro") else 2 if "Pro Max" in name else 1 if re.fullmatch(r"iPhone \d+", name) else 0
    return (version, generation, flavour)


if not phones:
    sys.exit("No iPhone simulator is installed.")
print(max(phones, key=rank)[1]["udid"])
