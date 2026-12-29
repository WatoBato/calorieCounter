"""Fails when a tracked file or a commit holds something private: an email, a key, a home path or a session link.

Prints file:line, or the commit, and the kind of find, never the text itself.

Usage: python3 tools/checkPrivacy.py
"""
import os
import re
import subprocess
import sys
from pathlib import Path

emailKind = "email address"
# The patterns are written so that they do not match their own source.
patterns = {
    emailKind: rb"[\w.+-]{1,64}@(?![23]x\.)[\w-]+(?:\.[\w-]+)*\.[A-Za-z]{2,}\b",  # not icon@2x.png
    "API key": rb"(?<![\w-])sk-(?=[\w-]*\d)[\w-]{16,}|AIza[\w-]{30,}|gh[pousr]_[A-Za-z0-9]{20,}"
               rb"|github_pat_\w{20,}|\b(?:AKIA|ASIA)[0-9A-Z]{16}\b",
    "private key": rb"-----BEGIN [A-Z ]*PRIVATE KEY",
    # Two word characters before the slash mean a web address or a longer path.
    "machine path": rb"(?<!\w\w)/(?:home|Users|root)/|/tmp/[c]laude",
    "session link": rb"claude\.ai/(?:code/session|chat/|share/)|\bsession_[0-9A-Za-z]{20,}",
}
patterns = {kind: re.compile(pattern) for kind, pattern in patterns.items()}
allowed = re.compile(
    rb"no-?reply@.+|.+@users\.noreply\.github\.com|.+@(?:[\w-]+\.)*example\.com|git@github\.com", re.IGNORECASE)


def findIssues(data):
    """Returns (line number, kind) for each find in the bytes of one file."""
    isBinary = b"\0" in data[:8000]
    issues = []
    for number, line in enumerate(data.splitlines(), 1):
        for kind, pattern in patterns.items():
            if isBinary and kind == emailKind:  # random bytes can look like an address
                continue
            if any(not allowed.fullmatch(match.group()) for match in pattern.finditer(line)):
                issues.append((number, kind))
    return issues


def checkFiles(root, names):
    """Returns one "file:line: kind" text for each find."""
    found = []
    for name in names:
        path = Path(root, name)
        if path.is_symlink():
            data = os.fsencode(os.readlink(path))
        elif path.is_file():
            data = path.read_bytes()
        else:  # deleted but not yet committed
            continue
        found += [f"{name}:{number}: {kind}" for number, kind in findIssues(data)]
    return found


def checkCommits(root):
    """Returns one "commit: kind" text for each find in the authors and messages of all commits."""
    log = subprocess.run(["git", "-C", root, "log", "--all", "-z", "--format=%h%n%ae%n%ce%n%B"], check=True, capture_output=True).stdout
    found = []
    for commit in filter(None, log.split(b"\0")):
        name, _, text = commit.partition(b"\n")
        found += [f"commit {name.decode()}: {kind}" for _, kind in findIssues(text)]
    return found


def main():
    root = Path(__file__).resolve().parent.parent
    listing = subprocess.run(["git", "-C", root, "ls-files", "-z"], check=True, capture_output=True).stdout
    names = [os.fsdecode(name) for name in listing.split(b"\0") if name]
    found = checkFiles(root, names) + checkCommits(root)
    print("\n".join(found + [f"{len(names)} files checked, {len(found)} private items found"]))
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
