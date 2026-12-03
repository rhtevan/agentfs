#!/usr/bin/env python3
"""regen-indexes.py — Regenerate the managed (L1 collection) indexes of an AgentFS root.

Usage: python3 regen-indexes.py <agents_root> [--check] [--only c1,c2]

  agents_root  ~/.agents (USER) or ./.agents (PROJECT)
  --check      build in memory and compare; write nothing; exit 3 on drift
  --only       comma-separated subset of the registry

Registry (collection -> generator):
  skills     regen-skill-index.py           one row per */SKILL.md
  knowledge  okf-bundle-index/rebuild-index.sh  one row per bundle */index.md
  plugins    native                          one row per */plugin.json (goose manifest:
                                             name, version, description — read only)
  scripts    native                          one row per *.sh / *.py + subdirectories,
                                             from the '# name — description' header;
                                             optional '# Group: X' header groups rows
  profiles   native                          one row per */SOUL.md (PROJECT scope);
                                             Updated = SOUL.md mtime, so memory writes
                                             do not churn the index

A collection is regenerated when its directory exists and either holds at
least one item or already has a managed (marked) index — so deleting the
last item empties the table instead of leaving a stale row. A collection
with no items and an unmarked index (e.g. a scaffold seed) is left alone.
Every managed index ends with a line starting with
MARKER_PREFIX (AGENTFS_INDEX_MARKER, agentfs-contract.sh): post-write.sh
and the post-write-enforce plugin skip an
index.md only when it carries that marker (AGENTS.md Rule 6 "auto-generated
index.md"). Unmarked index.md files (root index, knowledge bundle indexes)
are hand-maintained and are logged like any other write.

Writes only when the content differs (no mtime or git churn).

L0 root index (hand-maintained, never written here): a full run (no --only)
lints <agents_root>/index.md — every top-level content directory (not
hidden, not in ROOT_META) must be linked from it, and every relative link
in it must resolve. Findings are warnings ("root index: ...", exit 1).
L2 knowledge bundle internals are not regenerated (okf skills own them;
post-edit.sh audits them read-only).

Exit codes: 0 = ok, 1 = warnings, 2 = usage error, 3 = drift (--check)
"""

import datetime
import json
import os
import re
import subprocess
import sys

# Marker text lives in ~/.agents/scripts/agentfs-contract.sh (single source).
sys.path.insert(0, os.path.expanduser("~/.agents/scripts"))
try:
    from agentfs_contract import INDEX_MARKER as MARKER_PREFIX
except ImportError:
    MARKER_PREFIX = None
if not MARKER_PREFIX:
    # Fail closed: an unmarked generated index would read as hand-maintained.
    print("ERROR: AGENTFS_INDEX_MARKER not found (~/.agents/scripts/agentfs-contract.sh "
          "or agentfs_contract.py missing) — refusing to write unmarked indexes", file=sys.stderr)
    sys.exit(2)
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REBUILD_KNOWLEDGE = os.path.expanduser(
    "~/.agents/skills/okf-bundle-index/scripts/rebuild-index.sh")
SCRIPT_EXT = (".sh", ".py")
SCRIPT_SKIP = {"index.md", "README.md", "__pycache__"}  # __pycache__: gitignored bytecode


def marker(collection):
    return (f"{MARKER_PREFIX} by regen-indexes.py ({collection}) — do not edit; "
            f"overwritten on the next post-write -->")


def first_sentence(text, limit=200):
    text = " ".join(text.split())
    m = re.search(r"(?<=[.!?])\s+(?=[A-Z0-9(`'\"])", text)
    s = text[:m.start()] if m else text
    return s if len(s) <= limit else s[:limit - 1].rstrip() + "…"


def cell(text):
    return text.replace("|", "\\|")


def write_if_changed(path, content, check):
    old = None
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            old = f.read()
    if old == content:
        return "unchanged"
    if check:
        return "drift"
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)
    return "updated"


# ── plugins ─────────────────────────────────────────────────────────
def gen_plugins(d):
    rows, warns = [], []
    for name in sorted(os.listdir(d)):
        p = os.path.join(d, name)
        if name.startswith(".") or not os.path.isdir(p):
            continue
        mf = os.path.join(p, "plugin.json")
        if not os.path.isfile(mf):
            warns.append(f"plugins/{name}: no plugin.json — not a goose plugin, skipped")
            continue
        try:
            with open(mf, encoding="utf-8") as f:
                m = json.load(f)
        except (OSError, ValueError) as e:
            warns.append(f"plugins/{name}/plugin.json: unreadable ({e})")
            continue
        pname = m.get("name") or name
        if pname != name:
            warns.append(f"plugins/{name}: manifest name '{pname}' != directory name")
        comps = []
        if os.path.isfile(os.path.join(p, "hooks", "hooks.json")):
            comps.append("hooks")
        sk = os.path.join(p, "skills")
        if os.path.isdir(sk):
            skills = sorted(x for x in os.listdir(sk)
                            if os.path.isfile(os.path.join(sk, x, "SKILL.md")))
            if skills:
                comps.append("skills: " + ", ".join(f"`{pname}:{s}`" for s in skills))
        rows.append(f"| [{pname}](./{name}/plugin.json) | {m.get('version', '—')} | "
                    f"{', '.join(comps) or '—'} | {cell(first_sentence(m.get('description', '')))} |")
    out = [
        "# Plugins Index", "",
        f"> {len(rows)} plugins | Goose hook plugins for deterministic enforcement of",
        "> AGENTS.md rules. Full behaviour and version history live in each",
        "> plugin's `plugin.json`; Purpose is its first sentence.", "",
        "| Plugin | Version | Components | Purpose |",
        "|--------|---------|------------|---------|",
        *rows, "", marker("plugins"),
    ]
    return "\n".join(out) + "\n", warns


# ── scripts ─────────────────────────────────────────────────────────
def script_header(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        lines = f.read().splitlines()[:60]
    group = next((m.group(1).strip() for l in lines
                  if (m := re.match(r"^#\s*Group:\s*(.+)", l))), None)
    i = 1 if lines and lines[0].startswith("#!") else 0
    block = []
    if i < len(lines) and lines[i].lstrip().startswith(('"""', "'''")):
        q = lines[i].lstrip()[:3]
        first = lines[i].lstrip()[3:]
        for l in [first] + lines[i + 1:]:
            if q in l:
                block.append(l.split(q)[0].strip())
                break
            if not l.strip() and block:
                break
            block.append(l.strip())
    else:
        for l in lines[i:]:
            if not l.startswith("#") or l.strip() == "#":
                break
            block.append(l.lstrip("#").strip())
    text = " ".join(x for x in block if x)
    m = re.match(r"\S+(?:\s+v\S+)?\s+[—–]\s+(.*)", text) or re.match(r"\S+\s+-\s+(.*)", text)
    desc = first_sentence(m.group(1) if m else text, 160)
    return (desc[:1].upper() + desc[1:]) or "(no header description)", group


def gen_scripts(d):
    entries, warns, dirs = [], [], []
    for name in sorted(os.listdir(d)):
        p = os.path.join(d, name)
        if name.startswith(".") or name in SCRIPT_SKIP:
            continue
        if os.path.isdir(p):
            files = sorted(x for x in os.listdir(p) if not x.startswith("."))
            more = "…" if len(files) > 3 else ""
            dirs.append(f"| [{name}/](./{name}/) | {len(files)} file(s): "
                        f"{cell(', '.join(files[:3]))}{more} |")
        elif name.endswith(SCRIPT_EXT):
            desc, group = script_header(p)
            if desc == "(no header description)":
                warns.append(f"scripts/{name}: no '# name — description' header")
            entries.append((group, f"| [{name}](./{name}) | {cell(desc)} |"))
    head = ["| Script | Purpose |", "|--------|---------|"]
    readme = os.path.isfile(os.path.join(d, "README.md"))
    out = [
        "# Scripts Index", "",
        f"> {len(entries)} scripts, {len(dirs)} directories | AGENTS-specific scripts for",
        "> the root workflow (skill scripts stay in their skill directories).",
        "> Purpose comes from each script's `# name — description` header."
        + (" Deep documentation: [README.md](./README.md)." if readme else ""), "",
    ]
    groups = sorted({g for g, _ in entries if g})
    if groups:
        for g in groups + [None]:
            rows = [r for gg, r in entries if gg == g]
            if rows:
                out += [f"## {g or 'Other'}", "", *head, *rows, ""]
    else:
        out += [*head, *[r for _, r in entries], ""]
    if dirs:
        out += ["## Directories", "", "| Directory | Contents |",
                "|-----------|----------|", *dirs, ""]
    out.append(marker("scripts"))
    return "\n".join(out) + "\n", warns


# ── knowledge (wraps okf-bundle-index) ──────────────────────────────
def gen_knowledge(d):
    if not os.path.isfile(REBUILD_KNOWLEDGE):
        return None, ["knowledge: okf-bundle-index not installed — index left as is"]
    r = subprocess.run(["bash", REBUILD_KNOWLEDGE, d, "Knowledge"],
                       capture_output=True, text=True)
    body = r.stdout.rstrip()
    if r.returncode != 0 or not body:
        return None, [f"knowledge: rebuild-index.sh failed (rc={r.returncode}) — index left as is"]
    body = "\n".join(l for l in body.splitlines() if not l.startswith(MARKER_PREFIX)).rstrip()
    return body + "\n\n" + marker("knowledge") + "\n", []


# ── profiles (PROJECT scope) ────────────────────────────────────────
def gen_profiles(d):
    rows, warns = [], []
    for name in sorted(os.listdir(d)):
        p = os.path.join(d, name)
        if name.startswith(".") or not os.path.isdir(p):
            continue
        soul = os.path.join(p, "SOUL.md")
        if not os.path.isfile(soul):
            warns.append(f"profiles/{name}: no SOUL.md — not a profile, skipped")
            continue
        ts = datetime.datetime.fromtimestamp(os.stat(soul).st_mtime).strftime("%Y-%m-%d %H:%M")
        mem = [f"[{label}](./{name}/memories/{f})"
               for label, f in (("memories/", "MEMORY.md"), ("USER.md", "USER.md"))
               if os.path.isfile(os.path.join(p, "memories", f))]
        rows.append((ts, f"| {name} | [SOUL.md](./{name}/SOUL.md) | {' · '.join(mem) or '—'} | {ts} |"))
    rows.sort(key=lambda r: r[0], reverse=True)  # stable: name order within a minute
    out = [
        "# Agent Profiles", "",
        f"> {len(rows)} profiles | Named agent profiles for multi-agent collaboration.",
        "> Each profile defines a distinct ROLE with its own identity (SOUL.md)",
        "> and memories. Sorted newest-first by SOUL.md modification time.", "",
        "| Profile | Identity | Memories | Updated |",
        "|---------|----------|----------|---------|",
        *[r for _, r in rows], "", marker("profiles"),
    ]
    return "\n".join(out) + "\n", warns


def _dirs_with(d, f):
    return sum(os.path.isfile(os.path.join(d, x, f)) for x in os.listdir(d))


COUNTERS = {
    "skills": lambda d: _dirs_with(d, "SKILL.md"),
    "knowledge": lambda d: _dirs_with(d, "index.md"),
    "plugins": lambda d: _dirs_with(d, "plugin.json"),
    "scripts": lambda d: sum(
        not x.startswith(".") and x not in SCRIPT_SKIP
        and (os.path.isdir(os.path.join(d, x)) or x.endswith(SCRIPT_EXT))
        for x in os.listdir(d)),
    "profiles": lambda d: _dirs_with(d, "SOUL.md"),
}
GENERATORS = {"plugins": gen_plugins, "scripts": gen_scripts,
              "knowledge": gen_knowledge, "profiles": gen_profiles}
REGISTRY = ["skills", "knowledge", "plugins", "scripts", "profiles"]


ROOT_META = {"assets"}  # top-level dirs that are not agent content (Jekyll site assets)


def lint_root(root):
    """L0: top-level content dirs covered by a row; relative links resolve."""
    idx = os.path.join(root, "index.md")
    if not os.path.isfile(idx):
        return ["root index: index.md missing"]
    with open(idx, encoding="utf-8", errors="replace") as f:
        links = re.findall(r"\]\(([^)\s#]+)", f.read())
    rel = [l for l in links if not re.match(r"^[a-z]+:", l)]
    warns = [f"root index: broken link {l}" for l in rel
             if not os.path.exists(os.path.normpath(os.path.join(root, l)))]
    targets = {os.path.normpath(l).split(os.sep)[0] for l in rel}
    for name in sorted(os.listdir(root)):
        if (os.path.isdir(os.path.join(root, name)) and not name.startswith(".")
                and name not in ROOT_META and name not in targets):
            warns.append(f"root index: {name}/ has no row")
    return warns


def is_managed(index_path):
    try:
        with open(index_path, encoding="utf-8", errors="replace") as f:
            return MARKER_PREFIX in f.read()
    except OSError:
        return False


def run_skills(root, check):
    d = os.path.join(root, "skills")
    cmd = [sys.executable, os.path.join(SCRIPT_DIR, "regen-skill-index.py"), d]
    if check:
        cmd.append("--check")
    r = subprocess.run(cmd, capture_output=True, text=True)
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    return r.returncode


def main():
    args = sys.argv[1:]
    check = "--check" in args
    only = None
    if "--only" in args:
        i = args.index("--only")
        if i + 1 >= len(args):
            print("ERROR: --only needs a value", file=sys.stderr)
            sys.exit(2)
        only = set(args[i + 1].split(","))
        del args[i:i + 2]
    pos = [a for a in args if a != "--check"]
    if len(pos) != 1 or not os.path.isdir(pos[0]):
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        sys.exit(2)
    root = os.path.abspath(pos[0])
    if only and not only <= set(REGISTRY):
        print(f"ERROR: unknown collection(s): {sorted(only - set(REGISTRY))}", file=sys.stderr)
        sys.exit(2)

    worst = 0
    for c in REGISTRY:
        if only and c not in only:
            continue
        d = os.path.join(root, c)
        if not os.path.isdir(d):
            continue
        # Gate: items present, or an already-managed index (last item deleted)
        if COUNTERS[c](d) == 0 and not is_managed(os.path.join(d, "index.md")):
            continue
        if c == "skills":
            rc = run_skills(root, check)
            worst = max(worst, rc if rc in (1, 3) else 0)
            continue
        content, warns = GENERATORS[c](d)
        for w in warns:
            print(f"  ⚠️  {w}")
        if warns:
            worst = max(worst, 1)
        if content is None:
            continue
        status = write_if_changed(os.path.join(d, "index.md"), content, check)
        icon = "❌" if status == "drift" else "✅"
        print(f"  {icon} {c}/index.md: {status}")
        if status == "drift":
            worst = 3
    if not only:
        for w in lint_root(root):
            print(f"  ⚠️  {w}")
            worst = max(worst, 1)
    sys.exit(worst)


if __name__ == "__main__":
    main()
