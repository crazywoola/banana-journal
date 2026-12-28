"""Exercise the actual hook scanner with synthetic blobs and an isolated Git index."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as directory:
    work = Path(directory)
    env = {
        "PATH": os.environ["PATH"],
        "HOME": directory,
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_INDEX_FILE": str(work / ".git" / "test-index"),
        "CI": "true",
    }

    def git(*args):
        subprocess.run(["git", *args], cwd=work, env=env, check=True)

    def scan(blocked, *flags):
        result = subprocess.run(
            [sys.executable, root / "Scripts/check-secrets.py", *flags],
            cwd=work, env=env, capture_output=True,
        )
        output = result.stdout + result.stderr
        if result.returncode != int(blocked) or (blocked and b"1 " not in output):
            sys.exit("Unexpected credential scanner result")
        if b"synthetic" in output:
            sys.exit("Scanner exposed fixture contents or filename")

    git("init", "--quiet", "--template=")
    (work / ".gitignore").write_bytes((root / ".gitignore").read_bytes())
    git("add", ".gitignore")
    fixture = work / "synthetic.txt"
    clean = b"let token = super.insertDictationResultPlaceholder"
    for prefix in [b"sk-", b"sk-proj-", b"sk-svcacct-", b"sk-admin-"]:
        fixture.write_bytes(b"fixture_" + prefix + b"synthetic" * 3)
        git("add", fixture.name)
        fixture.write_bytes(clean)
        scan(True)
        scan(True, "--all")
    git("add", fixture.name)
    scan(False)

    pin = work / "BananaJournal.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    pin.parent.mkdir(parents=True)
    header = '{"originHash": "' + "a" * 64 + '", "pins": '
    pin.write_text(header + '[{"untrusted": "' + "b" * 64 + '"}]}')
    git("add", str(pin))
    scan(True, "--all")
    pin.write_text(header + '[], "version": 3}')
    git("add", str(pin))
    scan(False, "--all")

    for filename in [".env.local", "OpenAI.xcconfig", "OPENAI_API_KEY.txt", "Journal.sqlite-wal",
                     "DraftMedia.json", "Media/synthetic.jpg", "library/Media/synthetic.mov", "BananaJournal-export.zip",
                     "Config/Signing.local.xcconfig", ".WorkspaceReset/Draft.json", "WorkspaceDetached",
                     "DeepSeek.xcconfig", "DEEPSEEK_API_KEY.txt", "sparkle-private.txt",
                     "ExportOptions.plist", "dist/release.dmg", "AuthKey_example.p8"]:
        git("check-ignore", "--quiet", filename)
    project = work / "project.pbxproj"
    for attribute in ['"DEVELOPMENT_TEAM[sdk=macosx*]"', 'DEVELOPMENT_TEAM', 'DevelopmentTeam']:
        project.write_text(attribute + ' = EXAMPLE123;\n')
        git("add", project.name)
        scan(True, "--all")
    project.write_text("CODE_SIGN_IDENTITY = \"-\";\n")
    git("add", project.name)
    scan(False, "--all")
    private = work / "OpenAI.xcconfig"
    private.write_bytes(b"synthetic")
    git("add", "-f", private.name)
    scan(True, "--all")
print("Credential scanner and ignore rules passed")
