"""Samples are made up, and joined from parts so that this file passes the check."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

from checkPrivacy import checkCommits, checkFiles, findIssues

at = "@"
fill = "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
privateSamples = {
    "email address": ["jo.doe" + at + "mail.test", "https://jo:pass" + at + "host.test/x", "a" + at + "notexample.com"],
    "API key": ["sk-" + "ant-api03-" + fill, "sk-" + "proj-" + fill, "AI" + "za" + fill, "gh" + "p_" + fill,
                "github" + "_pat_" + fill, "AK" + "IA" + "ABCDEFGH12345678"],
    "private key": ["-----BEGIN " + "PRIVATE KEY-----", "-----BEGIN " + "RSA PRIVATE KEY-----"],
    "machine path": ["/ho" + "me/jo/app", "-I/Us" + "ers/jo/lib", "file:///ro" + "ot/x", "/tmp/" + "claude-0/x"],
    "session link": ["https://claude" + ".ai/code/session_x", "https://claude" + ".ai/chat/x", "session" + "_" + fill],
}
publicSamples = [
    "noreply" + at + "anthropic.com", "1+jo" + at + "users.noreply.github.com", "jo" + at + "mail.example.com",
    "git" + at + "github.com:owner/repo.git", "uses: actions/checkout" + at + "v7.0.1", "icon" + at + "2x.png",
    "sk-" + "ant-your-key-goes-here", "task-" + fill, "https://example.com/ho" + "me/page", "https://claude" + ".ai/code",
]


class CheckPrivacyTests(unittest.TestCase):
    def testFindsPrivateText(self):
        for kind, samples in privateSamples.items():
            for sample in samples:
                with self.subTest(sample=sample):
                    self.assertEqual(findIssues(f'first\nvalue = "{sample}"\n'.encode()), [(2, kind)])

    def testPassesPublicText(self):
        for sample in publicSamples:
            with self.subTest(sample=sample):
                self.assertEqual(findIssues(sample.encode()), [])

    def testAllowedAddressDoesNotHideAnother(self):
        line = "noreply" + at + "a.test, jo" + at + "mail.test"
        self.assertEqual(findIssues(line.encode()), [(1, "email address")])

    def testBinaryFilesSkipOnlyEmails(self):
        path = privateSamples["machine path"][0]
        self.assertEqual(findIssues(b"\0 a" + at.encode() + b"b.cd"), [])
        self.assertEqual(findIssues(b"\0 " + path.encode()), [(1, "machine path")])

    def testReadsAuthorsAndMessagesOfCommits(self):
        with tempfile.TemporaryDirectory() as root:
            def git(*arguments, email):
                person = {f"GIT_{role}_{part}": value for role in ("AUTHOR", "COMMITTER") for part, value in (("NAME", "Jo"), ("EMAIL", email))}
                subprocess.run(["git", "-C", root, *arguments], check=True, capture_output=True, env={**os.environ, **person})
            public = "1+jo" + at + "users.noreply.github.com"
            git("init", email=public)
            git("commit", "--allow-empty", "--no-gpg-sign", "-m", "fine", email=public)
            self.assertEqual(checkCommits(root), [])
            git("commit", "--allow-empty", "--no-gpg-sign", "-m", "fine", email="jo.doe" + at + "mail.test")
            git("commit", "--allow-empty", "--no-gpg-sign", "-m", "see /ho" + "me/jo", email=public)
            self.assertEqual([find.split(": ")[1] for find in checkCommits(root)], ["machine path", "email address", "email address"])

    def testReportsFileAndLineOnly(self):
        secret = privateSamples["API key"][0]
        with tempfile.TemporaryDirectory() as root:
            Path(root, "good.txt").write_text("fine\n")
            Path(root, "bad file.txt").write_text(f"\n\n{secret}\n")
            os.symlink(privateSamples["machine path"][0], Path(root, "link"))
            found = checkFiles(root, ["good.txt", "bad file.txt", "link", "gone.txt"])
        self.assertEqual(found, ["bad file.txt:3: API key", "link:1: machine path"])


if __name__ == "__main__":
    unittest.main()
