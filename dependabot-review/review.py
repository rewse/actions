"""Rates the risk of a Dependabot update with a Strands agent on Bedrock.

The agent reads the checkout and the review inputs through the read-only tools
in review_tools and returns a structured verdict, which this script writes to
a file as one line of JSON. Any failure exits 1 without writing the file, so a
caller that finds no verdict treats the update as unrated.

Environment:
  AWS_BEARER_TOKEN_BEDROCK: Bedrock API key.
  AWS_REGION: Region of the Bedrock endpoint.
  BEDROCK_MODEL: Bedrock model ID or inference profile ID.
"""

import argparse
import logging
import os
import sys
from pathlib import Path
from typing import Literal

from botocore.config import Config
from pydantic import BaseModel
from review_tools import make_tools
from strands import Agent
from strands.models import BedrockModel

MAX_TURNS = 40


class Verdict(BaseModel):
    """The risk rating that the agent returns for an update."""

    risk: Literal["low", "medium", "high"]
    summary: str
    reasons: list[str]


def build_agent(model_id: str, region: str, api_key: str, tools: list) -> Agent:
    """Returns an agent that calls the Bedrock model with the given tools."""
    model = BedrockModel(
        model_id=model_id,
        region_name=region,
        api_key=api_key,
        boto_client_config=Config(
            retries={"total_max_attempts": 3, "mode": "standard"}
        ),
    )
    # A callback handler of None keeps the model output out of the public
    # workflow log; the default handler prints it to stdout. Loading tools
    # from ./tools/ stays off so that the agent has only the given tools,
    # whatever the checkout holds.
    return Agent(
        model=model,
        tools=tools,
        callback_handler=None,
        load_tools_from_directory=False,
    )


def rate(agent, prompt: str) -> Verdict:
    """Runs the agent on prompt and returns its verdict.

    Raises:
      RuntimeError: The agent finished without a structured verdict.
    """
    result = agent(prompt, structured_output_model=Verdict, limits={"turns": MAX_TURNS})
    if result.structured_output is None:
        raise RuntimeError("the agent returned no verdict")
    return result.structured_output


def _parse_args(argv: list[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--workspace", required=True, type=Path, help="checkout to review"
    )
    parser.add_argument(
        "--input", required=True, type=Path, help="review inputs directory"
    )
    parser.add_argument("--prompt", required=True, type=Path, help="prompt file")
    parser.add_argument("--output", required=True, type=Path, help="verdict JSON file")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    """Writes the verdict to --output and returns 0, or returns 1 on failure."""
    args = _parse_args(argv)
    # Strands logs tool failures with tracebacks that hold paths and patterns
    # that the model chose, and stderr goes to the public workflow log.
    logging.getLogger("strands").setLevel(logging.CRITICAL)
    try:
        api_key = os.environ["AWS_BEARER_TOKEN_BEDROCK"]
        region = os.environ["AWS_REGION"]
        model_id = os.environ["BEDROCK_MODEL"]
        prompt = args.prompt.read_text()
        tools = make_tools([args.workspace, args.input], args.workspace)
        agent = build_agent(model_id, region, api_key, tools)
        verdict = rate(agent, prompt)
        args.output.write_text(verdict.model_dump_json() + "\n")
    except Exception as e:  # noqa: BLE001
        # Only the type name is printed, because an exception message can
        # contain the API key or text that the model produced.
        print(f"review failed: {type(e).__name__}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
