"""Hold every ``runs-on`` declaration to a single line.

Which runner a lane selects is not asserted here.
"""

from __future__ import annotations

import typing as typ
from pathlib import Path

import pytest
import yaml
from test_workflow_contracts import jobs_of

if typ.TYPE_CHECKING:
    from typing import Any

REPO_ROOT: Path = Path(__file__).resolve().parents[1]
WORKFLOWS: Path = REPO_ROOT / ".github" / "workflows"


@pytest.fixture(scope="module")
def release() -> dict[str, Any]:
    """Parse the release workflow once for the module."""
    return yaml.safe_load((WORKFLOWS / "release.yml").read_text(encoding="utf-8"))


@pytest.fixture(scope="module")
def ci() -> dict[str, Any]:
    """Parse the CI workflow once for the module."""
    return yaml.safe_load((WORKFLOWS / "ci.yml").read_text(encoding="utf-8"))


def test_no_runner_selection_hides_a_line_break(
    release: dict[str, Any], ci: dict[str, Any]
) -> None:
    """Every ``runs-on`` parses to a single line.

    A folded scalar keeps the break of a more-indented continuation, so
    the parsed value carries a newline inside the expression. GitHub
    evaluates it regardless and the job lands on the right runner, which
    is exactly why a green run proves nothing and this reads the parsed
    document instead.

    Read across both workflows rather than the CI lanes alone: the
    release matrix takes its label from an expression too, and the fault
    is a property of the declaration, not of which lane declares it.

    Mutation: indenting the continuation of ``checks``'s ``runs-on`` one
    level deeper failed this contract.
    """
    for name, workflow in (("release.yml", release), ("ci.yml", ci)):
        for job, spec in jobs_of(workflow).items():
            declaration = spec.get("runs-on", "")
            assert "\n" not in str(declaration), (
                f"{name}:{job} declares a runs-on carrying a line break, so "
                f"the expression is split across lines: {declaration!r}"
            )
