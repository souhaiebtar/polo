#!/usr/bin/env python3
"""Release helper for Polo File Manager.

Commands:
  bump   Compute the next semantic version from commits since the last release
         tag, update debian/changelog and src/Common/Main.vala, and write
         release_notes.md.
  notes  Generate release_notes.md from the top entry of debian/changelog
         (used when building a release from a manually pushed tag).

The version scheme and bump rules are documented in VERSIONING.md.
"""

import argparse
import datetime
import email.utils
import re
import subprocess
import sys
import textwrap

CHANGELOG_FILE = "debian/changelog"
MAIN_VALA_FILE = "src/Common/Main.vala"
NOTES_FILE = "release_notes.md"
SEMVER_RE = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)$")
VERSION_RE = re.compile(r"^[^\s]+ \(([^)]+)\)")
DEFAULT_MAINTAINER = "souhaiebtar <tarhounisouhaieb@gmail.com>"


def log(msg):
    print(msg, file=sys.stderr)


def run_git(*args):
    return subprocess.check_output(["git", *args], text=True, stderr=subprocess.PIPE).strip()


def parse_semver(text):
    """Return (major, minor, patch) from a tag or Debian version, or None."""
    match = SEMVER_RE.match(text.strip())
    if match:
        return tuple(int(x) for x in match.groups())
    # Debian versions such as 18.8.5+trixie1
    match = re.match(r"^(\d+)\.(\d+)\.(\d+)(?:[+~.-].*)?$", text.strip())
    if match:
        return tuple(int(x) for x in match.groups())
    return None


def latest_version_tag():
    """Find the highest semantic version tag reachable from HEAD."""
    try:
        tags = run_git("tag", "--merged", "HEAD", "--list", "v*").splitlines()
    except subprocess.CalledProcessError:
        tags = run_git("tag", "--list", "v*").splitlines()

    best = None
    for tag in tags:
        tag = tag.strip()
        ver = parse_semver(tag)
        if ver is not None and (best is None or ver > best[0]):
            best = (ver, tag)
    return best


def commits_since(tag):
    if tag:
        rev_range = f"{tag}..HEAD"
    else:
        rev_range = "HEAD"

    out = run_git("log", rev_range, "--pretty=format:%H%x1f%s%x1f%b%x1e")
    commits = []
    for record in out.split("\x1e"):
        if not record.strip():
            continue
        parts = record.strip("\n").split("\x1f", 2)
        if len(parts) < 2:
            continue
        sha = parts[0]
        subject = parts[1]
        body = parts[2] if len(parts) > 2 else ""
        commits.append((sha.strip(), subject.strip(), body.strip()))
    return commits


def determine_bump(commits):
    """Decide major/minor/patch from commit messages (Conventional Commits)."""
    ranks = {"patch": 1, "minor": 2, "major": 3}

    explicit = 0
    for _sha, subject, body in commits:
        for match in re.finditer(r"\[bump:(major|minor|patch)\]", subject + "\n" + body, re.IGNORECASE):
            explicit = max(explicit, ranks[match.group(1).lower()])
    if explicit:
        return ["patch", "minor", "major"][explicit - 1]

    for _sha, subject, body in commits:
        if re.search(r"BREAKING[ -]CHANGE", body):
            return "major"
        if re.match(r"^[A-Za-z][\w-]*(\([^)]*\))?!:", subject):
            return "major"

    for _sha, subject, _body in commits:
        if re.match(r"^feat(\([^)]*\))?:", subject):
            return "minor"

    return "patch"


def bump_tuple(version, kind):
    major, minor, patch = version
    if kind == "major":
        return (major + 1, 0, 0)
    if kind == "minor":
        return (major, minor + 1, 0)
    return (major, minor, patch + 1)


def split_top_entry(content):
    """Split debian/changelog into (top_entry, rest) preserving formatting."""
    match = re.match(r"^([^\n]+)\n\n(.*?)\n -- ([^\n]+)\n", content, re.S)
    if not match:
        raise ValueError("Could not parse top stanza of debian/changelog")
    header, body, signature = match.groups()
    rest = content[match.end():]
    return header, body, signature.strip(), rest


def parse_bullets(body):
    """Extract bullet items (joining Debian continuation lines)."""
    bullets = []
    for line in body.splitlines():
        if not line.strip():
            continue
        match = re.match(r"^\s*\*\s+(.*)$", line)
        if match:
            bullets.append(match.group(1).strip())
        elif bullets and line.startswith(" "):
            bullets[-1] = (bullets[-1] + " " + line.strip()).strip()
    return bullets


def maintainer_from_signature(signature):
    # Signature looks like: "Name <email>  Tue, 29 Dec 2026 12:00:00 +0100"
    identity = re.split(r"\s{2,}", signature.strip())[0].strip()
    return identity if identity else DEFAULT_MAINTAINER


def format_debian_bullets(bullets):
    lines = []
    for bullet in bullets:
        lines.append(textwrap.fill(bullet, width=78, initial_indent="  * ", subsequent_indent="    "))
    return "\n".join(lines)


def write_release_notes(version, bullets, previous_tag=None):
    title = f"# Polo File Manager v{version}"
    lines = [title, ""]
    lines.append("Debian 13 (trixie) release.")
    if previous_tag:
        lines.append("")
        lines.append(f"Changes since `{previous_tag}`:")
    lines.append("")
    lines.append("## Changelog")
    lines.append("")
    if bullets:
        for bullet in bullets:
            lines.append(f"- {bullet}")
    else:
        lines.append("- No user-visible changes.")
    lines.append("")
    with open(NOTES_FILE, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")


def cmd_bump(args):
    try:
        with open(CHANGELOG_FILE, "r", encoding="utf-8") as handle:
            changelog = handle.read()
        header, _body, signature, _rest = split_top_entry(changelog)
    except (OSError, ValueError) as exc:
        log(f"E: {exc}")
        return 1

    changelog_version_match = VERSION_RE.match(header)
    changelog_version = changelog_version_match.group(1) if changelog_version_match else ""

    latest = latest_version_tag()
    candidates = []
    if latest is not None:
        candidates.append(latest[0])
        base_tag = latest[1]
    else:
        base_tag = None
    parsed_changelog_version = parse_semver(changelog_version)
    if parsed_changelog_version is not None:
        candidates.append(parsed_changelog_version)

    if not candidates:
        log("E: Could not determine current version from git tags or debian/changelog")
        return 1
    base_version = max(candidates)

    commits = commits_since(base_tag)
    if not commits:
        log(f"E: No commits since {base_tag or 'initial commit'}; nothing to release")
        return 1

    kind = args.type or determine_bump(commits)
    version_tuple = bump_tuple(base_version, kind)
    version = "%d.%d.%d" % version_tuple

    changelog_base = parse_semver(changelog_version)
    # Skip already-published versions: never reuse a version that is already
    # in debian/changelog or tagged.
    while True:
        taken = (changelog_base is not None and version_tuple == changelog_base)
        if not taken and latest is not None and version_tuple == latest[0]:
            taken = True
        if not taken:
            break
        version_tuple = bump_tuple(version_tuple, "patch")
        version = "%d.%d.%d" % version_tuple
    version = "%d.%d.%d" % version_tuple

    bullets = []
    for _sha, subject, _body in commits:
        subject = subject.strip()
        if not subject:
            continue
        if subject.startswith("Merge ") or subject.startswith("chore(release):"):
            continue
        if subject not in bullets:
            bullets.append(subject)

    maintainer = maintainer_from_signature(signature) or DEFAULT_MAINTAINER
    now = email.utils.format_datetime(datetime.datetime.now().astimezone())

    entry = f"polo-file-manager ({version}) trixie; urgency=medium\n\n"
    entry += format_debian_bullets(bullets) + "\n"
    entry += f"\n -- {maintainer}  {now}\n\n"

    with open(CHANGELOG_FILE, "w", encoding="utf-8") as handle:
        handle.write(entry + changelog)

    with open(MAIN_VALA_FILE, "r", encoding="utf-8") as handle:
        main_vala = handle.read()
    updated = re.sub(
        r'(public const string AppVersion = ")[^"]*(";)',
        rf"\g<1>{version}\g<2>",
        main_vala,
        count=1,
    )
    if updated == main_vala and f'AppVersion = "{version}"' not in main_vala:
        log("E: Could not update AppVersion in src/Common/Main.vala")
        return 1
    with open(MAIN_VALA_FILE, "w", encoding="utf-8") as handle:
        handle.write(updated)

    write_release_notes(version, bullets, base_tag)

    log(f"Release {version}: {kind} bump from {'.'.join(map(str, base_version))} ({len(bullets)} changes)")
    print(version)
    return 0


def cmd_notes(args):
    try:
        with open(CHANGELOG_FILE, "r", encoding="utf-8") as handle:
            changelog = handle.read()
        header, body, _signature, _rest = split_top_entry(changelog)
    except (OSError, ValueError) as exc:
        log(f"E: {exc}")
        return 1

    match = VERSION_RE.match(header)
    changelog_version = match.group(1) if match else ""
    bullets = parse_bullets(body)

    version = changelog_version
    if args.tag:
        tag_version = args.tag[1:] if args.tag.startswith("v") else args.tag
        if parse_semver(tag_version) != parse_semver(changelog_version):
            log(f"W: tag {args.tag} does not match debian/changelog version {changelog_version}")
        version = tag_version

    write_release_notes(version, bullets)
    print(version)
    return 0


def main():
    parser = argparse.ArgumentParser(description="Polo release helper")
    sub = parser.add_subparsers(dest="command", required=True)

    bump = sub.add_parser("bump", help="Bump version and update changelog")
    bump.add_argument("--type", choices=["major", "minor", "patch"], default=None,
                      help="Force the bump type instead of detecting from commits")
    bump.set_defaults(func=cmd_bump)

    notes = sub.add_parser("notes", help="Generate release notes from debian/changelog")
    notes.add_argument("--tag", default=None, help="Release tag, e.g. v18.8.6")
    notes.set_defaults(func=cmd_notes)

    args = parser.parse_args()
    sys.exit(args.func(args))


if __name__ == "__main__":
    main()
