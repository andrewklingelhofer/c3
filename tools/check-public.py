#!/usr/bin/env python3
"""Read-only preflight for the current branch, index and non-ignored source files."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LIMIT = 100 * 1024 * 1024
PRIVATE_DIRS = {".git", ".vercel", ".wrangler", "node_modules", "xcuserdata", ".build", ".next"}
PRIVATE_NAMES = {"signing.local.xcconfig", "otoni-review-code.txt", "invite.txt", ".tether-cli.json"}
PRIVATE_TYPES = {".p8", ".pem", ".key", ".p12", ".pfx", ".cer", ".mobileprovision",
                 ".provisionprofile", ".keychain-db", ".ipa", ".dmg", ".zip", ".pkg",
                 ".sqlite", ".sqlite3", ".dump", ".log", ".env", ".xcarchive", ".xcresult", ".dsym"}


def git(*args, data=None):
    return subprocess.check_output(["git", *args], input=data)


def check_path(path):
    name = path.name.lower()
    if (name in PRIVATE_NAMES or
            (name.endswith(".txt") and any(key in name for key in ("review-code", "access-code", "invite-code"))) or
            (name.startswith((".env", ".dev.vars")) and name not in {".env.example", ".dev.vars.example"}) or
            any(part.lower() in PRIVATE_DIRS or Path(part).suffix.lower() in PRIVATE_TYPES for part in path.parts)):
        sys.exit(f"Review private or generated file before publishing: {path}")


def scan(*args, data=None, cwd=ROOT):
    subprocess.run(["gitleaks", *args, "--redact=100", "--no-banner", "--config", str(ROOT / ".gitleaks.toml")],
                   input=data, cwd=cwd, check=True)


def main():
    os.chdir(ROOT)
    if not shutil.which("gitleaks"):
        sys.exit("Install Gitleaks 8.30.1 and add it to PATH first.")
    if git("rev-parse", "--is-shallow-repository").strip() == b"true":
        sys.exit("Full history is required. Run git fetch --unshallow first.")

    # Check paths even when a file was subsequently deleted. Include the staged blobs too.
    paths = set()
    for raw in git("log", "HEAD", "--format=", "--name-only", "--no-renames", "-z").split(b"\0"):
        if raw:
            paths.add(Path(os.fsdecode(raw)))
    objects = set(git("rev-list", "--objects", "--no-object-names", "HEAD").splitlines())
    for record in git("ls-files", "-s", "-z").split(b"\0"):
        if record:
            info, name = record.split(b"\t", 1)
            mode, oid, stage = info.split()
            if mode not in (b"100644", b"100755") or stage != b"0":
                sys.exit("Review symlinks, submodules or unresolved merges before publishing.")
            paths.add(Path(os.fsdecode(name)))
            objects.add(oid)
    for path in sorted(paths):
        check_path(path)
    for row in git("cat-file", "--batch-check", data=b"\n".join(objects) + b"\n").splitlines():
        fields = row.split()
        if len(fields) != 3 or int(fields[2]) >= LIMIT:
            sys.exit(f"Review missing or oversized object {fields[0].decode()} before publishing.")

    scan("git", "--log-opts=HEAD", ".")
    scan("stdin", data=git("log", "HEAD", "--format=%an <%ae>%n%cn <%ce>%n%B"))
    if git("diff", "--cached", "--name-only", "-z"):
        with tempfile.TemporaryDirectory(prefix="otoni-index-") as temp:
            git("checkout-index", "--all", "--prefix=" + temp + os.sep)
            scan("dir", ".", cwd=temp)

    # A directory scan of the checkout would read ignored production env files and build products.
    with tempfile.TemporaryDirectory(prefix="otoni-source-") as temp:
        files = set(git("ls-files", "--cached", "--others", "--exclude-standard", "-z").split(b"\0"))
        count = 0
        for raw in sorted(files - {b""}):
            path = Path(os.fsdecode(raw))
            check_path(path)
            if path.is_symlink() or any(p.is_symlink() for p in path.parents):
                sys.exit(f"Review symbolic link {path} before publishing.")
            if not path.exists():
                continue
            if not path.is_file() or path.stat().st_size >= LIMIT:
                sys.exit(f"Review unexpected or oversized file {path} before publishing.")
            dest = Path(temp) / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, dest)
            count += 1
        scan("dir", ".", cwd=temp)
    print(f"Checked {count} source files, the index and {len(objects)} Git objects reachable from HEAD or the index.")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
