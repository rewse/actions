"""Read-only file tools that the review agent may call.

The agent reads text that upstream authors wrote, such as a pull request body
and a diff, so every tool resolves symlinks before checking a path and refuses
anything outside the allowed roots. The tools never run a shell, and they cap
how much they return so that the model context stays bounded.
"""

import os
import re
from collections.abc import Sequence
from pathlib import Path

from strands import tool

READ_MAX_LINES = 400
READ_MAX_BYTES = 64 * 1024
LIST_MAX_ENTRIES = 500
GREP_MAX_RESULTS = 100
GREP_MAX_LINE_CHARS = 300
GREP_MAX_FILE_BYTES = 1024 * 1024


class PathDenied(ValueError):
    """A path is missing or resolves outside every allowed root."""


def _resolve_roots(roots: Sequence[Path]) -> list[Path]:
    return [Path(root).resolve(strict=True) for root in roots]


def _inside(path: Path, roots: Sequence[Path]) -> bool:
    return any(path.is_relative_to(root) for root in roots)


def resolve_path(path: str, roots: Sequence[Path], base: Path) -> Path:
    """Resolves path, relative to base, and checks it against roots.

    Raises:
      PathDenied: The path does not exist or resolves outside every root.
    """
    candidate = Path(path)
    if not candidate.is_absolute():
        candidate = Path(base) / candidate
    try:
        resolved = candidate.resolve(strict=True)
    except (OSError, RuntimeError) as e:
        raise PathDenied(f"path does not exist: {path}") from e
    if not _inside(resolved, _resolve_roots(roots)):
        raise PathDenied(f"path is outside the allowed directories: {path}")
    return resolved


def read_text(
    path: str,
    roots: Sequence[Path],
    base: Path,
    offset: int = 0,
    limit: int = READ_MAX_LINES,
) -> str:
    """Returns lines of a file, numbered from 1, within the read caps."""
    resolved = resolve_path(path, roots, base)
    if not resolved.is_file():
        raise ValueError(f"not a regular file: {path}")
    offset = max(0, offset)
    limit = max(1, min(limit, READ_MAX_LINES))

    out: list[str] = []
    size = 0
    note = ""
    with resolved.open("rb") as f:
        for _ in range(offset):
            if _read_line(f) is None:
                break
        number = offset
        while True:
            read = _read_line(f)
            if read is None:
                break
            raw, cut = read
            number += 1
            if len(out) == limit:
                note = (
                    f"[truncated: showed {limit} lines; "
                    f"read again with offset={number - 1} for more]"
                )
                break
            prefix = f"{number}: "
            text = raw.decode("utf-8", "replace")
            line_size = len(prefix.encode()) + len(text.encode()) + 1
            if cut:
                line_size += len(_LINE_CUT)
            if out and size + line_size > READ_MAX_BYTES:
                note = (
                    f"[truncated: output exceeded {READ_MAX_BYTES} bytes; "
                    f"read again with offset={number - 1} for more]"
                )
                break
            if not out and line_size > READ_MAX_BYTES:
                # A line that alone exceeds the cap is shortened so that the
                # next call can start after it instead of at the same offset.
                room = READ_MAX_BYTES - len(prefix.encode()) - len(_LINE_CUT) - 1
                text = text.encode()[:room].decode("utf-8", "ignore")
                cut = True
            if cut:
                text += _LINE_CUT
            line = prefix + text
            size += len(line.encode()) + 1
            out.append(line)
    if note:
        out.append(note)
    return "\n".join(out)


_LINE_CUT = " [line truncated]"


def _read_line(f) -> tuple[bytes, bool] | None:
    """Reads one newline-terminated line, keeping at most READ_MAX_BYTES of it.

    Returns None at end of file, or the kept bytes without the newline and
    whether bytes beyond the cap were discarded. The discarded bytes are read
    in bounded chunks, so memory stays bounded for any line length.
    """
    raw = f.readline(READ_MAX_BYTES)
    if not raw:
        return None
    if raw.endswith(b"\n"):
        return raw[:-1], False
    cut = False
    while True:
        rest = f.readline(READ_MAX_BYTES)
        if not rest or rest == b"\n":
            return raw, cut
        cut = True
        if rest.endswith(b"\n"):
            return raw, cut


def list_entries(path: str, roots: Sequence[Path], base: Path) -> str:
    """Lists a directory, one entry per line, with a / after directories."""
    resolved_roots = _resolve_roots(roots)
    resolved = resolve_path(path, resolved_roots, base)
    if not resolved.is_dir():
        raise ValueError(f"not a directory: {path}")

    names: list[str] = []
    with os.scandir(resolved) as it:
        entries = sorted(it, key=lambda e: e.name)
    for entry in entries:
        if entry.is_symlink():
            try:
                target = Path(entry.path).resolve(strict=True)
            except (OSError, RuntimeError):
                continue
            if not _inside(target, resolved_roots):
                continue
        names.append(entry.name + "/" if entry.is_dir() else entry.name)

    if not names:
        return "[empty directory]"
    out = names[:LIST_MAX_ENTRIES]
    if len(names) > LIST_MAX_ENTRIES:
        out.append(f"[truncated: {len(names) - LIST_MAX_ENTRIES} more entries]")
    return "\n".join(out)


def _grep_one(regex: re.Pattern, file: Path, label: str, want: int) -> list[str]:
    if file.stat().st_size > GREP_MAX_FILE_BYTES:
        return []
    data = file.read_bytes()
    if b"\0" in data:
        return []
    hits: list[str] = []
    for number, line in enumerate(data.decode("utf-8", "replace").splitlines(), 1):
        if regex.search(line):
            hits.append(f"{label}:{number}: {line[:GREP_MAX_LINE_CHARS]}")
            if len(hits) == want:
                break
    return hits


def grep_files(
    pattern: str,
    roots: Sequence[Path],
    base: Path,
    path: str = ".",
    max_results: int = GREP_MAX_RESULTS,
) -> str:
    """Searches text files under path for a Python regular expression."""
    regex = re.compile(pattern)
    resolved_roots = _resolve_roots(roots)
    resolved_base = Path(base).resolve(strict=True)
    start = resolve_path(path, resolved_roots, resolved_base)
    max_results = max(1, min(max_results, GREP_MAX_RESULTS))

    if start.is_file():
        files = [start]
    else:
        files = []
        for dirpath, dirnames, filenames in os.walk(start, followlinks=False):
            dirnames.sort()
            files.extend(Path(dirpath) / name for name in sorted(filenames))

    # One result beyond the cap tells whether to add the truncation note.
    want = max_results + 1
    hits: list[str] = []
    for file in files:
        try:
            real = resolve_path(str(file), resolved_roots, resolved_base)
        except PathDenied:
            continue
        if not real.is_file():
            continue
        label = (
            str(file.relative_to(resolved_base))
            if file.is_relative_to(resolved_base)
            else str(file)
        )
        hits.extend(_grep_one(regex, real, label, want - len(hits)))
        if len(hits) >= want:
            break

    if not hits:
        return "[no matches]"
    out = hits[:max_results]
    if len(hits) > max_results:
        out.append(f"[truncated: more than {max_results} matches]")
    return "\n".join(out)


def make_tools(roots: Sequence[Path], base: Path) -> list:
    """Returns the read_file, list_directory, and grep tools for an agent."""
    resolved_roots = _resolve_roots(roots)
    resolved_base = Path(base).resolve(strict=True)

    @tool
    def read_file(path: str, offset: int = 0, limit: int = READ_MAX_LINES) -> str:
        """Read a text file and return its lines prefixed with line numbers.

        Relative paths start at the checkout. Paths outside the checkout and
        the review inputs are refused. At most 400 lines or 64 KiB are
        returned per call; a "[truncated: ...]" line tells how to read more.

        Args:
            path: File path, relative to the checkout or absolute.
            offset: Number of lines to skip from the start of the file.
            limit: Maximum number of lines to return, up to 400.
        """
        return read_text(path, resolved_roots, resolved_base, offset, limit)

    @tool
    def list_directory(path: str = ".") -> str:
        """List a directory, one entry per line, with "/" after directories.

        Relative paths start at the checkout. Paths outside the checkout and
        the review inputs are refused. At most 500 entries are returned.

        Args:
            path: Directory path, relative to the checkout or absolute.
        """
        return list_entries(path, resolved_roots, resolved_base)

    @tool
    def grep(pattern: str, path: str = ".", max_results: int = GREP_MAX_RESULTS) -> str:
        """Search text files for a Python regular expression.

        Returns "path:line: text" for each matching line, with each line cut
        to 300 characters. Binary files and files over 1 MiB are skipped. At
        most 100 matches are returned.

        Args:
            pattern: Python regular expression to search for.
            path: File or directory to search, relative to the checkout or
                absolute.
            max_results: Maximum number of matches to return, up to 100.
        """
        return grep_files(pattern, resolved_roots, resolved_base, path, max_results)

    return [read_file, list_directory, grep]
