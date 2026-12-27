#!/usr/bin/env python3
"""Check Git's index, including partially staged files. Never print matching contents."""

import argparse
import json
import os
import re
import subprocess
import sys


CREDENTIAL = re.compile(
    rb"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----"
    # Private keys are sometimes copied as 32 hex-encoded bytes.
    rb"|(?<![0-9a-f])[0-9a-f]{64}(?![0-9a-f])"
    # Check OpenAI project, service account and admin credentials even inside
    # filenames and binary plists where there may be no word boundary.
    rb"|sk-(?:proj|svcacct|admin)-[a-z0-9_-]{8,}"
    rb"|(?<![a-z0-9])sk-[a-z0-9_-]{16,}"
    rb"|\b(?:gh[pousr]_|github_pat_|glpat-|xox[baprs]-|[rs]k_live_|AIza)[a-z0-9_-]{16,}"
    rb"|(?:AKIA|ASIA)[A-Z0-9]{16}\b"
    rb"|bearer\s+[a-z0-9._~+/-]{12,}"
    rb"|https?://[^/\s@:]+:[^/\s@]+@"
    # In code look for literal values. A Swift property reference is not a secret.
    rb"""|(?:token|api[_-]?key|password|secret|access[_-]?key)["']?(?:\s*:\s*String)?"""
    rb"""[ \t]*[:=][ \t]*["'][a-z0-9._~+/-]{10,}"""
    # Unquoted dotenv and YAML assignments start with the configuration key.
    rb"|(?m:^[ \t]*(?:export[ \t]+)?[\w.-]*(?:token|api[_-]?key|password|secret|access[_-]?key)"
    rb"[ \t]*[:=][ \t]*[a-z0-9._~+/-]{10,}[ \t]*(?:#|\r?$))",
    re.IGNORECASE,
)


def git(*args):
    return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL)


def paths(*args):
    return set(git(*args, "-z").split(b"\0")) - {b""}


def credential_input(path, data):
    # SwiftPM v3's originHash is a generated project fingerprint. Mask just
    # that first metadata field, never other values, pins, URLs or filenames.
    if path == b"BananaJournal.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved":
        return re.sub(rb'\A(\s*\{\s*"originHash"\s*:\s*)"[a-f0-9]{64}"(?=\s*,\s*"pins"\s*:)',
                      rb'\1""', data, count=1)
    return data


def check(scan_all):
    os.chdir(git("rev-parse", "--show-toplevel").rstrip(b"\n"))
    # Reject force-added private files even if their contents don't resemble a token.
    ignored = paths("ls-files", "--cached", "--ignored", "--exclude-per-directory=.gitignore")
    if not scan_all:
        staged = paths("diff", "--cached", "--no-renames", "--name-only", "--diff-filter=AMT")

    failures = 0
    for record in git("ls-files", "--stage", "-z").split(b"\0"):
        if not record:
            continue
        metadata, path = record.split(b"\t", 1)
        mode, oid, stage = metadata.split()
        if mode == b"160000" or stage != b"0" or (not scan_all and path not in staged):
            continue

        if path in ignored:
            reason = "文件应被 .gitignore 排除"
        else:
            data = git("cat-file", "blob", oid)
            if path.endswith((b".pbxproj", b".xcconfig", b"project.yml")) and re.search(
                rb"""(?:DEVELOPMENT_TEAM(?:\[sdk=[^\]]+\])?|DevelopmentTeam)["']?\s*[:=]\s*["']?[A-Z0-9]{10}\b""",
                data,
            ):
                reason = "本机 Xcode 团队设置"
            elif data.startswith(b"SQLite format 3\x00"):
                reason = "SQLite 数据库"
            elif re.search(rb"(?m)^<!-- bj:[0-9a-fA-F-]{36} -->\r?$", data):
                reason = "疑似日记正文"
            elif re.match(rb"^# \d{4}-\d\d-\d\d\r?\n\r?\n\d\d:\d\d(?:  [^\r\n]+)?\r?\n\r?\n", data):
                reason = "疑似 Markdown 日记导出"
            elif CREDENTIAL.search(credential_input(path, data)) or CREDENTIAL.search(path):
                reason = "疑似凭据"
            elif data.lstrip().startswith((b"{", b"[")) and all(
                key in data for key in (b'"day"', b'"text"', b'"createdAt"', b'"isStarred"')
            ):
                reason = "疑似日记备份"
            else:
                continue

        failures += 1
        # Filenames themselves can be private. Keep them out of CI logs.
        if not os.getenv("CI") and not CREDENTIAL.search(path):
            reason += " " + json.dumps(os.fsdecode(path), ensure_ascii=False)
        print(reason, file=sys.stderr)
    if failures:
        sys.exit(f"有 {failures} 个文件需要检查，请先移除敏感内容。")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--all", action="store_true", help="check all indexed files")
    try:
        check(parser.parse_args().all)
    except (subprocess.CalledProcessError, OSError):
        sys.exit("无法读取 Git 暂存区，检查未完成。")
