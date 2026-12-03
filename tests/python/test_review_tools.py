"""Tests for the read-only file tools in dependabot-review/review_tools.py."""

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
