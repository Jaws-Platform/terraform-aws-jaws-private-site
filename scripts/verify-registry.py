#!/usr/bin/env python3
"""Check a fresh registry download against a reviewed release, without providers."""

import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile


def digest(files):
    # Same manifest as Core's bucketengine.treeDigest, including dotfiles.
    tree = hashlib.sha256()
    for name, data in sorted(files):
        if "\n" in name or "\r" in name:
            raise ValueError(f"Invalid filename {name!r}")
        tree.update(f"{hashlib.sha256(data).hexdigest()}  {name}\n".encode())
    return tree.hexdigest()


def installed(root):
    for path in root.rglob("*"):
        name = path.relative_to(root)
        if name.parts[0] == ".git":
            continue
        if path.is_symlink() or not (path.is_file() or path.is_dir()):
            raise ValueError(f"Unexpected file {name}")
        if path.is_file():
            yield name.as_posix(), path.read_bytes()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version", help="exact X.Y.Z without the v")
    parser.add_argument("commit", help="reviewed full commit ID")
    parser.add_argument("--source", default="registry.opentofu.org/jaws-platform/jaws-private-site/aws")
    args = parser.parse_args()
    if not re.fullmatch(r"\d+\.\d+\.\d+", args.version) or not re.fullmatch(r"[a-f0-9]{40}", args.commit):
        parser.error("Expected X.Y.Z and a full commit ID")
    if not re.fullmatch(r"registry\.(?:opentofu\.org|terraform\.io)/[\w-]+/[\w-]+/[\w-]+", args.source):
        parser.error("Specify the fully qualified root address")

    tag = f"refs/tags/v{args.version}"
    if subprocess.check_output(["git", "rev-parse", tag + "^{commit}"], text=True).strip() != args.commit:
        raise SystemExit(f"{tag} does not match the reviewed commit")
    archive = subprocess.check_output(["git", "archive", "--format=tar", args.commit])
    entries = {""}
    files = []
    with tarfile.open(fileobj=io.BytesIO(archive)) as package:
        for entry in package:
            if entry.isdir():
                continue
            if not entry.isfile():
                raise ValueError(f"Unexpected archive entry {entry.name}")
            files.append((entry.name, package.extractfile(entry).read()))
            if re.fullmatch(r"modules/[\w-]+/[^/]+\.tf", entry.name):
                entries.add(entry.name.rsplit("/", 1)[0])
    expected = digest(files)
    print(f"{tag} {args.commit} ({len(files)} files) sha256:{expected}", flush=True)

    # Reusing a previous installation of the same package may omit dotfiles.
    # Fetch each entry point independently so every tree can be checked in full.
    for path in sorted(entries):
        source = args.source + ("//" + path if path else "")
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            config = {"module": {"check": {"source": source, "version": args.version}}}
            (root / "main.tf.json").write_text(json.dumps(config, indent=2))
            env = dict(os.environ, TF_DATA_DIR=str(root / ".terraform"))
            result = subprocess.run(["tofu", "get", "-no-color"], cwd=root, env=env)
            if result.returncode:
                raise SystemExit(result.returncode)
            manifest = json.loads((root / ".terraform/modules/modules.json").read_text())
            [selected] = [m for m in manifest["Modules"] if m["Key"] == "check"]
            package = root / ".terraform/modules/check"
            if (selected["Source"] != source or selected["Version"] != args.version or
                    root / selected["Dir"] != package / path or not (package / path).is_dir()):
                raise SystemExit(f"Unexpected module selection: {selected}")
            actual = digest(installed(package))
            if actual != expected:
                raise SystemExit(f"Content mismatch for {source}: {actual} != {expected}")
            print(f"Verified {source} {args.version}", flush=True)


if __name__ == "__main__":
    main()
