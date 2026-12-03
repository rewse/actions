"""Tests for the review agent entry point in dependabot-review/review.py."""

import json
from types import SimpleNamespace

import pytest
import review
from pydantic import ValidationError
from review import Verdict


class FakeAgent:
    """Records each call and returns a result or raises a given exception."""

    def __init__(self, structured_output=None, error=None):
        self.structured_output = structured_output
        self.error = error
        self.calls = []

    def __call__(self, prompt, **kwargs):
        self.calls.append((prompt, kwargs))
        if self.error is not None:
            raise self.error
        return SimpleNamespace(structured_output=self.structured_output)


@pytest.fixture
def paths(tmp_path):
    workspace = tmp_path / "workspace"
    inputs = tmp_path / "input"
    workspace.mkdir()
    inputs.mkdir()
    prompt = inputs / "prompt.md"
    prompt.write_text("Rate this update.\n")
    return {
        "workspace": workspace,
        "input": inputs,
        "prompt": prompt,
        "output": tmp_path / "verdict.json",
    }


@pytest.fixture
def bedrock_env(monkeypatch):
    monkeypatch.setenv("AWS_BEARER_TOKEN_BEDROCK", "sk-X")
    monkeypatch.setenv("AWS_REGION", "us-east-1")
    monkeypatch.setenv("BEDROCK_MODEL", "global.example-model")


def _argv(paths):
    return [
        "--workspace",
        str(paths["workspace"]),
        "--input",
        str(paths["input"]),
        "--prompt",
        str(paths["prompt"]),
        "--output",
        str(paths["output"]),
    ]


def test_verdict_rejects_unknown_risk():
    with pytest.raises(ValidationError):
        Verdict(risk="none", summary="s", reasons=["r"])


def test_rate_returns_structured_output():
    verdict = Verdict(risk="medium", summary="s", reasons=["r"])
    agent = FakeAgent(structured_output=verdict)

    assert review.rate(agent, "p") is verdict
    prompt, kwargs = agent.calls[0]
    assert prompt == "p"
    assert kwargs["structured_output_model"] is Verdict
    assert kwargs["limits"] == {"turns": 40}


def test_run_raises_without_verdict():
    with pytest.raises(RuntimeError):
        review.rate(FakeAgent(structured_output=None), "p")


def test_main_writes_verdict(monkeypatch, paths, bedrock_env):
    agent = FakeAgent(structured_output=Verdict(risk="low", summary="s", reasons=["r"]))
    built = {}

    def fake_build_agent(model_id, region, api_key, tools):
        built.update(model_id=model_id, region=region, api_key=api_key, tools=tools)
        return agent

    monkeypatch.setattr(review, "build_agent", fake_build_agent)

    assert review.main(_argv(paths)) == 0
    assert json.loads(paths["output"].read_text()) == {
        "risk": "low",
        "summary": "s",
        "reasons": ["r"],
    }
    assert built["model_id"] == "global.example-model"
    assert built["region"] == "us-east-1"
    assert built["api_key"] == "sk-X"
    assert [t.tool_name for t in built["tools"]] == [
        "read_file",
        "list_directory",
        "grep",
    ]
    assert agent.calls[0][0] == "Rate this update.\n"


def test_main_fails_closed(monkeypatch, capsys, paths, bedrock_env):
    agent = FakeAgent(error=Exception("key=sk-X"))
    monkeypatch.setattr(review, "build_agent", lambda *args, **kwargs: agent)

    assert review.main(_argv(paths)) == 1
    assert not paths["output"].exists()
    captured = capsys.readouterr()
    assert "sk-X" not in captured.err
    assert "sk-X" not in captured.out


def test_main_requires_key(monkeypatch, paths, bedrock_env):
    monkeypatch.delenv("AWS_BEARER_TOKEN_BEDROCK")
    agent = FakeAgent(structured_output=Verdict(risk="low", summary="s", reasons=["r"]))
    monkeypatch.setattr(review, "build_agent", lambda *args, **kwargs: agent)

    assert review.main(_argv(paths)) == 1
    assert not paths["output"].exists()
    assert agent.calls == []
