"""Tests for the read-only file tools in dependabot-review/agent/review_tools.py."""

import pytest
from review_tools import (
    PathDenied,
    grep_files,
    list_entries,
    make_tools,
    read_text,
)


@pytest.fixture
def env(tmp_path):
    repo = tmp_path / "repo"
    inputs = tmp_path / "input"
    repo.mkdir()
    inputs.mkdir()
    (repo / "a.txt").write_text("hello\nworld\n")
    (inputs / "diff.patch").write_text("+added line\n")
    return {"base": repo, "inputs": inputs, "roots": [repo, inputs], "tmp": tmp_path}


def test_reads_file_in_root(env):
    out = read_text("a.txt", env["roots"], env["base"])
    assert "1: hello" in out


def test_rejects_parent_traversal(env):
    with pytest.raises(PathDenied):
        read_text("../input/../../x", env["roots"], env["base"])


def test_rejects_absolute_outside(env):
    with pytest.raises(PathDenied):
        read_text("/etc/passwd", env["roots"], env["base"])


def test_symlink_outside_denied(env):
    secret = env["tmp"] / "secret.txt"
    secret.write_text("SECRET\n")
    (env["base"] / "link").symlink_to(secret)

    with pytest.raises(PathDenied):
        read_text("link", env["roots"], env["base"])

    listing = list_entries(".", env["roots"], env["base"])
    assert "link" not in listing
    assert "SECRET" not in listing

    found = grep_files("SECRET", env["roots"], env["base"])
    assert "link" not in found
    assert "SECRET" not in found


def test_symlink_inside_allowed(env):
    (env["base"] / "alias").symlink_to(env["base"] / "a.txt")
    out = read_text("alias", env["roots"], env["base"])
    assert "1: hello" in out


def test_second_root_readable(env):
    out = read_text(str(env["inputs"] / "diff.patch"), env["roots"], env["base"])
    assert "1: +added line" in out


def test_read_caps(env):
    (env["base"] / "long.txt").write_text("".join(f"line {i}\n" for i in range(1000)))
    out = read_text("long.txt", env["roots"], env["base"])
    numbered = [line for line in out.splitlines() if not line.startswith("[")]
    assert len(numbered) == 400
    assert "[truncated" in out


def test_read_truncates_long_line(env):
    (env["base"] / "min.js").write_text("a" * 70_000 + "\nsecond\n")
    out = read_text("min.js", env["roots"], env["base"])
    lines = out.splitlines()
    assert lines[0].startswith("1: aaaa")
    assert lines[0].endswith("[line truncated]")
    assert len(out.encode()) <= 64 * 1024 + 200
    assert len(lines[0].encode()) + 1 <= 64 * 1024
    assert "2: second" in out or "offset=1" in lines[-1]
    assert "offset=0" not in out


def test_read_counts_long_line_once(env):
    (env["base"] / "min.js").write_text("a" * 70_000 + "\nsecond\n")
    out = read_text("min.js", env["roots"], env["base"], offset=1)
    assert out == "2: second"


def test_read_keeps_line_numbers_after_long_line(env):
    (env["base"] / "mid.js").write_text("first\n" + "b" * 200_000 + "\nthird\n")
    out = read_text("mid.js", env["roots"], env["base"])
    assert out.splitlines()[0] == "1: first"
    assert "offset=1" in out.splitlines()[-1]

    out = read_text("mid.js", env["roots"], env["base"], offset=1)
    lines = out.splitlines()
    assert lines[0].startswith("2: bbbb")
    assert lines[0].endswith("[line truncated]")
    assert "offset=2" in lines[-1]

    out = read_text("mid.js", env["roots"], env["base"], offset=2)
    assert out == "3: third"


def test_read_line_exactly_at_chunk_size_not_marked(env):
    (env["base"] / "exact.txt").write_text("c" * (64 * 1024) + "\nnext\n")
    out = read_text("exact.txt", env["roots"], env["base"], offset=1)
    assert out == "2: next"


def test_grep_caps(env):
    (env["base"] / "many.txt").write_text("match\n" * 500)
    out = grep_files("match", env["roots"], env["base"])
    lines = out.splitlines()
    hits = [line for line in lines if line.startswith("many.txt:")]
    assert len(hits) == 100
    assert any(line.startswith("[truncated") for line in lines)


def test_grep_skips_binary_and_large(env):
    (env["base"] / "binary.bin").write_bytes(b"needle\x00\n")
    (env["base"] / "large.txt").write_text("needle\n" + "x" * (1024 * 1024))
    out = grep_files("needle", env["roots"], env["base"])
    assert "binary.bin" not in out
    assert "large.txt" not in out


def test_make_tools_names(env):
    tools = make_tools(env["roots"], env["base"])
    assert [t.tool_name for t in tools] == ["read_file", "list_directory", "grep"]
