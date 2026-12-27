"""Require every enabled and disabled setting to survive olddefconfig."""
import argparse
import re
from pathlib import Path


def parse(text):
    items = {}
    for line in text.splitlines():
        match = re.fullmatch(r"(CONFIG_[A-Za-z0-9_]+)=(.+)|# (CONFIG_[A-Za-z0-9_]+) is not set", line)
        if match:
            key, value, disabled = match.groups()
            key = key or disabled
            if key in items:
                raise ValueError("Duplicate option " + key)
            items[key] = value or "n"
        elif "CONFIG_" in line and not line.startswith("#"):
            raise ValueError("Invalid config line " + line)
    if not items:
        raise ValueError("Empty configuration")
    return items


def check(fragment, generated):
    expected = parse(fragment)
    found = parse(generated)
    return {k: (v, found.get(k)) for k, v in expected.items() if found.get(k) != v}


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("fragment", type=Path)
    cli.add_argument("generated", type=Path)
    args = cli.parse_args()
    fragment = args.fragment.read_text()
    errors = check(fragment, args.generated.read_text())
    for k, (wish, result) in errors.items():
        print(f"{k} expected {wish}, got {result}")
    print(f"{len(parse(fragment))} settings, {len(errors)} discrepancies")
    raise SystemExit(1 if errors else 0)
