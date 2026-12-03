"""agentfs_contract.py — Python view of scripts/agentfs-contract.sh.

agentfs-contract.sh stays the single source of truth; this module parses
its `export NAME="value"` lines so Python code never copies a literal.

    sys.path.insert(0, os.path.expanduser("~/.agents/scripts"))
    from agentfs_contract import INDEX_MARKER, is_managed_index

INDEX_MARKER is None when the contract (or the name) is missing. Callers
fail closed: generators refuse to write, skip-checks treat every index.md
as hand-maintained.
"""
# Group: Contract & sync
import os
import re

CONTRACT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "agentfs-contract.sh")


def contract_value(name, path=CONTRACT):
    try:
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
    except OSError:
        return None
    m = re.search(r'^export\s+%s="([^"]*)"' % re.escape(name), text, re.M)
    return m.group(1) if m else None


INDEX_MARKER = contract_value("AGENTFS_INDEX_MARKER")


def is_managed_index(path):
    """True when path is a file carrying the managed-index marker."""
    if not INDEX_MARKER or not os.path.isfile(path):
        return False
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return INDEX_MARKER in fh.read()
    except OSError:
        return False
