"""Streaming reader for KSP ConfigNode files (.cfg, .sfs, ModuleManager.ConfigCache).

Saves and the ModuleManager cache run to tens of megabytes, so this reads line
by line and only keeps the nodes asked for.
"""

from pathlib import Path
from typing import Iterable, Iterator


def _lines(source) -> Iterable[str]:
    if isinstance(source, (str, Path)) and Path(source).exists():
        with open(source, encoding="utf-8", errors="replace") as f:
            yield from f
    else:
        yield from source


def iter_nodes(source, node_name: str) -> Iterator[dict]:
    """Yield the values of every node called node_name, at any depth.

    Each node comes back as a dict of its own `key = value` lines (child nodes
    are skipped). A repeated key keeps its first value.
    source: a file path, or an iterable of lines.
    """
    stack = []          # names of the open nodes
    pending = None      # a node name waiting for its "{"
    current = []        # one dict per open node we're collecting, else None
    for raw in _lines(source):
        line = raw.strip()
        if line.startswith("//"):
            continue
        # A node can open on its name's line ("NAME {") or the next one.
        if line.endswith("{"):
            name = line[:-1].strip() or pending or ""
            stack.append(name)
            current.append({} if name == node_name else None)
            pending = None
            continue
        if line == "}":
            if stack:
                stack.pop()
                done = current.pop()
                if done is not None:
                    yield done
            pending = None
            continue
        if "=" in line:
            pending = None
            if current and current[-1] is not None:
                key, _, value = line.partition("=")
                current[-1].setdefault(key.strip(), value.strip())
            continue
        pending = line or pending
