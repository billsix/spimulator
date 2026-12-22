#!/usr/bin/env python3
# ---------------------------------------------------------------------------
# SHARED, VENDORED TOOL -- keep every copy byte-identical.
# Canonical: runClaudeInContainer tasks/reference/ci_local.py
#   (github.com/billsix/runClaudeInContainer). Edit the canonical, then re-copy
#   it over every vendored copy. Mirrored in runCrushInContainer tasks/reference/
#   and its baked client copy.
# Vendored into each project's tools/, where the project's `make ci-local`
#   target runs it from the repo root (on the host or nested in the sandbox):
#     python3 tools/ci_local.py [--list] [--cached] [--skip FILE[:JOB]=REASON]
# Convention: git-workflow-conventions.md, "Run every CI job locally before
#   asking to merge".
# ---------------------------------------------------------------------------
"""Run, locally, the commands a project's CI runs, and report each job.

The projects' CI files are thin wrappers over the Makefile: each job checks the
repository out and runs one or two ``make <target>`` lines.  So the local gate
before a merge is those same lines.  This tool reads them from the CI files
themselves (``.github/workflows/*.yml`` and ``.gitlab-ci.yml``) each time it
runs, so a job added to a workflow is run here the next time, with no list to
keep in step.

A step runs here only when every line of its command is a ``make`` command.
Everything else is reported as *not run* with the reason, and the agent names
those steps in the merge request as unverified locally:

* a step that is not a ``make`` command (``apt-get``, ``cmake``, ``echo``);
* a step whose command uses a workflow expression (``${{ matrix.book }}``);
* a step whose ``if:`` is false on Linux or cannot be evaluated here;
* a step with a ``shell:`` other than bash or sh (``pwsh``);
* a job that runs only on Windows or macOS;
* a job that mentions ``secrets.`` (it logs in, publishes or deploys);
* a job or workflow the Makefile names with ``--skip``, with its reason.

Each run step uses the environment CI gives it, as far as that applies here:
``CI=true``, the step's ``working-directory``, ``bash -e``, and, unless
``--cached`` is given, ``BUILDAH_LAYERS=false``.  The last makes every
``podman build`` skip the layer cache, the way a fresh runner builds, so a
package that changed upstream since the last local build shows up here and
not first in CI.  ``docker`` does not read that variable.

Within a job, the steps run in order and the first failure ends the job, as
on a runner.  Every job runs even when an earlier one failed.  The exit
status is 1 if any job failed, 2 for a usage or CI-file error, else 0.
"""

import argparse
import dataclasses
import enum
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import time
from collections.abc import Mapping, Sequence
from typing import Any

try:
    import yaml
except ImportError:
    sys.exit("ci_local.py needs PyYAML: dnf install python3-pyyaml")

GITLAB_RESERVED_KEYS: frozenset[str] = frozenset(
    {
        "after_script",
        "before_script",
        "cache",
        "default",
        "image",
        "include",
        "services",
        "stages",
        "variables",
        "workflow",
    }
)

# A workflow `if:` that only compares the runner's OS, e.g.
# "runner.os == 'Linux'": group 1 is the operator, group 2 the OS name.
OS_CONDITION: re.Pattern[str] = re.compile(
    r"""^\s*runner\.os\s*(==|!=)\s*'(\w+)'\s*$"""
)

FAILURE_TAIL_LINES: int = 30


class Outcome(enum.Enum):
    """What happened to one job.

    Members:
        PASS: every step that runs here ran and passed.
        FAIL: a step failed; the job's later steps did not run.
        NOT_RUN: no step of the job runs here (each step says why).
        SKIPPED: the Makefile's ``--skip`` names the job or its file.
    """

    PASS = "PASS"
    FAIL = "FAIL"
    NOT_RUN = "NOT RUN"
    SKIPPED = "SKIPPED"


@dataclasses.dataclass(frozen=True)
class Step:
    """One command a CI job runs.

    Attributes:
        name: the step's name, or its command when it has none.
        command: the shell text CI runs.
        directory: the working directory, relative to the repo root.
        not_run_reason: why this tool does not run it, or None if it does.
    """

    name: str
    command: str
    directory: str
    not_run_reason: str | None


@dataclasses.dataclass(frozen=True)
class Job:
    """One CI job and the steps it runs.

    Attributes:
        source: the CI file's name (``checks.yml``, ``.gitlab-ci.yml``).
        name: the job's id in that file.
        steps: the job's command steps, in order.
        not_run_reason: why no step of it runs here, or None.
    """

    source: str
    name: str
    steps: tuple[Step, ...]
    not_run_reason: str | None

    @property
    def label(self) -> str:
        """The job's name as ``--skip`` and the summary write it.

        Returns:
            str: ``<file>:<job>``.
        """
        return f"{self.source}:{self.name}"


def os_condition_holds(expression: str) -> bool | None:
    """Evaluate a step's ``if:`` for a Linux runner, where possible.

    Only ``runner.os == '<name>'`` and ``runner.os != '<name>'`` are
    understood; a ``${{ }}`` wrapper is allowed.

    Args:
        expression: the ``if:`` text.

    Returns:
        bool | None: whether the step runs on Linux, or None when the
        expression is anything else.

    Example:
        >>> os_condition_holds("runner.os == 'Linux'")
        True
        >>> os_condition_holds("${{ runner.os != 'Windows' }}")
        True
        >>> os_condition_holds("runner.os == 'macOS'")
        False
        >>> os_condition_holds("github.event_name == 'push'") is None
        True
    """
    inner: str = expression.strip()
    if inner.startswith("${{") and inner.endswith("}}"):
        inner = inner[3:-2]
    found: re.Match[str] | None = OS_CONDITION.match(inner)
    if found is None:
        return None
    operator: str
    name: str
    operator, name = found.groups()
    return (name == "Linux") == (operator == "==")


def command_not_run_reason(command: str) -> str | None:
    """Say why a step's command is not run here, if it is not.

    Args:
        command: the step's shell text.

    Returns:
        str | None: the reason, or None when every non-blank line is a
        ``make`` command with no workflow expression.

    Example:
        >>> command_not_run_reason("make check-format MINIMAL_IMAGE=1") is None
        True
        >>> command_not_run_reason("make\\nmake test") is None
        True
        >>> command_not_run_reason("sudo apt-get install -y gnat")
        'not a make command'
        >>> command_not_run_reason("make ${{ matrix.book }}")
        'uses a workflow expression'
    """
    if "${{" in command:
        return "uses a workflow expression"
    lines: list[str] = [line.strip() for line in command.splitlines() if line.strip()]
    # Every line is a `make` command ("make" alone or followed by a space).
    if lines and all(re.match(r"make(\s|$)", line) for line in lines):
        return None
    return "not a make command"


def github_step_not_run_reason(step: Mapping[str, Any]) -> str | None:
    """Say why a GitHub Actions ``run:`` step is not run here, if it is not.

    Args:
        step: the step's mapping from the workflow file.

    Returns:
        str | None: the reason, or None when it runs here.

    Example:
        >>> github_step_not_run_reason({"run": "make test"}) is None
        True
        >>> github_step_not_run_reason(
        ...     {"run": "make build", "if": "runner.os == 'Windows'"}
        ... )
        'its if: is false on Linux'
        >>> github_step_not_run_reason({"run": "make", "shell": "pwsh"})
        'runs in pwsh'
    """
    condition: Any = step.get("if")
    if condition is not None:
        match os_condition_holds(str(condition)):
            case True:
                pass
            case False:
                return "its if: is false on Linux"
            case None:
                return f"its if: cannot be evaluated here ({condition})"
            case _:
                raise AssertionError("os_condition_holds returns bool or None")
    shell: str = str(step.get("shell", "bash"))
    if shell.split(maxsplit=1)[0] not in {"bash", "sh"}:
        return f"runs in {shell}"
    return command_not_run_reason(str(step["run"]))


def github_job_not_run_reason(job: Mapping[str, Any]) -> str | None:
    """Say why no step of a GitHub Actions job is run here, if so.

    Args:
        job: the job's mapping from the workflow file.

    Returns:
        str | None: the reason, or None when its steps are considered one by
        one.

    Example:
        >>> github_job_not_run_reason({"runs-on": "ubuntu-latest"}) is None
        True
        >>> github_job_not_run_reason({"runs-on": "windows-latest"})
        'runs on windows-latest'
        >>> github_job_not_run_reason(
        ...     {
        ...         "runs-on": "${{ matrix.os }}",
        ...         "strategy": {"matrix": {"os": ["windows-latest", "ubuntu-latest"]}},
        ...     }
        ... ) is None
        True
        >>> github_job_not_run_reason(
        ...     {
        ...         "runs-on": "${{ matrix.os }}",
        ...         "strategy": {"matrix": {"include": [{"os": "macos-latest"}]}},
        ...     }
        ... )
        'its matrix has no Linux runner (macos-latest)'
        >>> github_job_not_run_reason(
        ...     {
        ...         "runs-on": "ubuntu-latest",
        ...         "steps": [{"run": "echo ${{ secrets.T }}"}],
        ...     }
        ... )
        'uses secrets (logs in, publishes or deploys)'
    """
    if "secrets." in yaml.safe_dump(dict(job)):
        return "uses secrets (logs in, publishes or deploys)"
    runs_on: str = str(job.get("runs-on", ""))
    if "matrix.os" in runs_on:
        matrix: Mapping[str, Any] = job.get("strategy", {}).get("matrix", {})
        systems: list[str] = [str(name) for name in matrix.get("os", [])] + [
            str(entry["os"])
            for entry in matrix.get("include", [])
            if isinstance(entry, Mapping) and "os" in entry
        ]
        if any("ubuntu" in name for name in systems):
            return None
        return f"its matrix has no Linux runner ({', '.join(systems)})"
    if "windows" in runs_on or "macos" in runs_on:
        return f"runs on {runs_on}"
    return None


def plan_github_workflow(source: str, workflow: Mapping[str, Any]) -> list[Job]:
    """Turn one GitHub Actions workflow into the jobs and steps it runs.

    Steps without ``run:`` (``uses: actions/checkout``) are left out: the
    working tree is already checked out here.

    Args:
        source: the workflow's file name.
        workflow: the parsed workflow file.

    Returns:
        list[Job]: its jobs, in file order.

    Example:
        >>> jobs: list[Job] = plan_github_workflow(
        ...     "checks.yml",
        ...     {
        ...         "jobs": {
        ...             "format": {
        ...                 "runs-on": "ubuntu-latest",
        ...                 "steps": [
        ...                     {"uses": "actions/checkout@v5"},
        ...                     {
        ...                         "name": "make check-format",
        ...                         "working-directory": "python",
        ...                         "run": "make check-format",
        ...                     },
        ...                 ],
        ...             }
        ...         }
        ...     },
        ... )
        >>> step: Step = jobs[0].steps[0]
        >>> (jobs[0].label, step.directory, step.command)
        ('checks.yml:format', 'python', 'make check-format')
    """
    workflow_directory: str = str(
        workflow.get("defaults", {}).get("run", {}).get("working-directory", ".")
    )
    jobs: list[Job] = []
    job_name: str
    job: Mapping[str, Any]
    for job_name, job in workflow.get("jobs", {}).items():
        job_directory: str = str(
            job.get("defaults", {})
            .get("run", {})
            .get("working-directory", workflow_directory)
        )
        steps: tuple[Step, ...] = tuple(
            Step(
                name=str(step.get("name", step["run"])).strip(),
                command=str(step["run"]).strip(),
                directory=str(step.get("working-directory", job_directory)),
                not_run_reason=github_step_not_run_reason(step),
            )
            for step in job.get("steps", [])
            if "run" in step
        )
        jobs.append(
            Job(
                source=source,
                name=str(job_name),
                steps=steps,
                not_run_reason=github_job_not_run_reason(job),
            )
        )
    return jobs


def plan_gitlab_pipeline(source: str, pipeline: Mapping[str, Any]) -> list[Job]:
    """Turn a ``.gitlab-ci.yml`` into the jobs and steps it runs.

    Each line of a job's ``before_script`` (its own, else the default one)
    and ``script`` is one step.  Hidden jobs (a name starting with ``.``) are
    templates and are left out.

    Args:
        source: the file's name.
        pipeline: the parsed file.

    Returns:
        list[Job]: its jobs, in file order.

    Example:
        >>> jobs: list[Job] = plan_gitlab_pipeline(
        ...     ".gitlab-ci.yml",
        ...     {
        ...         "stages": ["check"],
        ...         ".template": {"script": ["make nothing"]},
        ...         "lint": {"script": ["make check-format", "echo done"]},
        ...     },
        ... )
        >>> jobs[0].label
        '.gitlab-ci.yml:lint'
        >>> [(step.command, step.not_run_reason) for step in jobs[0].steps]
        [('make check-format', None), ('echo done', 'not a make command')]
    """
    default_before: list[Any] = pipeline.get("default", {}).get(
        "before_script", pipeline.get("before_script", [])
    )
    jobs: list[Job] = []
    job_name: str
    job: Any
    for job_name, job in pipeline.items():
        if (
            job_name in GITLAB_RESERVED_KEYS
            or str(job_name).startswith(".")
            or not isinstance(job, Mapping)
            or "script" not in job
        ):
            continue
        lines: list[str] = [
            str(line)
            for line in [*job.get("before_script", default_before), *job["script"]]
        ]
        jobs.append(
            Job(
                source=source,
                name=str(job_name),
                steps=tuple(
                    Step(
                        name=line,
                        command=line,
                        directory=".",
                        not_run_reason=command_not_run_reason(line),
                    )
                    for line in lines
                ),
                not_run_reason=(
                    "uses secrets (logs in, publishes or deploys)"
                    if "secrets." in yaml.safe_dump(dict(job))
                    else None
                ),
            )
        )
    return jobs


def plan_repository(root: pathlib.Path) -> list[Job]:
    """Read every CI file in a repository.

    Args:
        root: the repository root.

    Returns:
        list[Job]: the jobs of ``.github/workflows/*.yml`` (by file name),
        then those of ``.gitlab-ci.yml``.
    """
    jobs: list[Job] = []
    workflows: list[pathlib.Path] = sorted(
        [
            *root.glob(".github/workflows/*.yml"),
            *root.glob(".github/workflows/*.yaml"),
        ]
    )
    path: pathlib.Path
    for path in workflows:
        jobs.extend(plan_github_workflow(path.name, yaml.safe_load(path.read_text())))
    gitlab: pathlib.Path = root / ".gitlab-ci.yml"
    if gitlab.is_file():
        jobs.extend(
            plan_gitlab_pipeline(gitlab.name, yaml.safe_load(gitlab.read_text()))
        )
    return jobs


def parse_skips(values: Sequence[str]) -> dict[str, str]:
    """Read the ``--skip FILE[:JOB]=REASON`` arguments.

    Args:
        values: the raw arguments.

    Returns:
        dict[str, str]: each ``FILE`` or ``FILE:JOB`` mapped to its reason.

    Raises:
        ValueError: an argument has no ``=REASON``.

    Example:
        >>> parse_skips(["release.yml=publishes a release"])
        {'release.yml': 'publishes a release'}
    """
    skips: dict[str, str] = {}
    value: str
    for value in values:
        target: str
        separator: str
        reason: str
        target, separator, reason = value.partition("=")
        if not separator or not reason.strip():
            raise ValueError(f"--skip {value!r} needs a reason: FILE[:JOB]=REASON")
        skips[target.strip()] = reason.strip()
    return skips


def skip_reason(job: Job, skips: Mapping[str, str]) -> str | None:
    """Find the ``--skip`` that names a job or its file.

    Args:
        job: the job.
        skips: the parsed ``--skip`` arguments.

    Returns:
        str | None: the reason given, or None.
    """
    return skips.get(job.label, skips.get(job.source))


def run_job(
    job: Job, root: pathlib.Path, environment: Mapping[str, str], log_dir: pathlib.Path
) -> Outcome:
    """Run a job's steps in order until one fails.

    Each step's output goes to its own log file; a failure prints that log's
    last lines.

    Args:
        job: the job.
        root: the repository root.
        environment: the environment for every step.
        log_dir: where the step logs go.

    Returns:
        Outcome: PASS, FAIL, or NOT_RUN when none of its steps runs here.
    """
    ran: int = 0
    index: int
    step: Step
    for index, step in enumerate(job.steps):
        if step.not_run_reason is not None:
            print(f"    not run: {step.name} ({step.not_run_reason})", flush=True)
            continue
        log: pathlib.Path = log_dir / (
            # Each run of characters other than letters, digits, '_', '.' and '-'
            # becomes one '_', so the log name is a safe file name.
            re.sub(r"[^\w.-]+", "_", f"{job.source}-{job.name}-{index}") + ".log"
        )
        print(f"    run: {step.command}  (in {step.directory}, log {log})", flush=True)
        started: float = time.monotonic()
        with log.open("w") as handle:
            status: int = subprocess.run(
                ["bash", "-e", "-c", step.command],
                cwd=root / step.directory,
                env=dict(environment),
                stdout=handle,
                stderr=subprocess.STDOUT,
                check=False,
            ).returncode
        minutes: float = (time.monotonic() - started) / 60
        ran += 1
        if status != 0:
            print(f"    FAIL (exit {status}, {minutes:.1f} min); last lines of {log}:")
            tail: list[str] = log.read_text(errors="replace").splitlines()[
                -FAILURE_TAIL_LINES:
            ]
            print("\n".join(f"      | {line}" for line in tail), flush=True)
            return Outcome.FAIL
        print(f"    ok ({minutes:.1f} min)", flush=True)
    return Outcome.PASS if ran else Outcome.NOT_RUN


def main() -> int:
    """Run the CI jobs of the repository in the current directory.

    Returns:
        int: 0 when no job failed, 1 when one did, 2 for a usage or CI-file
        error.
    """
    parser: argparse.ArgumentParser = argparse.ArgumentParser(
        description=__doc__.splitlines()[0]
    )
    parser.add_argument(
        "--list", action="store_true", help="print the plan and run nothing"
    )
    parser.add_argument(
        "--cached",
        action="store_true",
        help="let podman build reuse its layer cache (faster; not a fresh build)",
    )
    parser.add_argument(
        "--skip",
        action="append",
        default=[],
        metavar="FILE[:JOB]=REASON",
        help="never run this workflow file or job here (repeatable)",
    )
    parser.add_argument(
        "--only",
        action="append",
        default=[],
        metavar="FILE[:JOB]",
        help="run only these workflow files or jobs (repeatable)",
    )
    parser.add_argument(
        "--log-dir",
        type=pathlib.Path,
        help="where step logs go (default: a new temp dir)",
    )
    arguments: argparse.Namespace = parser.parse_args()

    root: pathlib.Path = pathlib.Path.cwd()
    try:
        skips: dict[str, str] = parse_skips(arguments.skip)
        jobs: list[Job] = plan_repository(root)
    except (ValueError, yaml.YAMLError) as error:
        print(f"ci_local.py: {error}", file=sys.stderr)
        return 2
    if not jobs:
        print(
            "ci_local.py: no .github/workflows/*.yml or .gitlab-ci.yml here",
            file=sys.stderr,
        )
        return 2
    known: set[str] = {job.label for job in jobs} | {job.source for job in jobs}
    unknown: list[str] = sorted(
        name for name in [*skips, *arguments.only] if name not in known
    )
    if unknown:
        print(
            f"ci_local.py: no such workflow or job: {', '.join(unknown)}"
            f" (known: {', '.join(sorted(known))})",
            file=sys.stderr,
        )
        return 2

    environment: dict[str, str] = {**os.environ, "CI": "true"}
    if not arguments.cached:
        environment["BUILDAH_LAYERS"] = "false"
    log_dir: pathlib.Path = arguments.log_dir or pathlib.Path(
        tempfile.mkdtemp(prefix="ci-local-")
    )
    log_dir.mkdir(parents=True, exist_ok=True)

    results: list[tuple[Job, Outcome, str]] = []
    job: Job
    for job in jobs:
        reason: str | None = skip_reason(job, skips) or job.not_run_reason
        if (
            arguments.only
            and job.label not in arguments.only
            and job.source not in arguments.only
        ):
            continue
        print(f"== {job.label}", flush=True)
        outcome: Outcome
        if reason is not None:
            outcome = (
                Outcome.SKIPPED
                if skip_reason(job, skips) is not None
                else Outcome.NOT_RUN
            )
            print(f"    {outcome.value}: {reason}", flush=True)
        elif arguments.list:
            step: Step
            for step in job.steps:
                verdict: str = (
                    f"not run ({step.not_run_reason})"
                    if step.not_run_reason
                    else f"run in {step.directory}"
                )
                first_line: str = step.command.splitlines()[0]
                more: str = " ..." if "\n" in step.command else ""
                print(f"    {first_line}{more}: {verdict}", flush=True)
            continue
        else:
            outcome = run_job(job, root, environment, log_dir)
            reason = ""
        results.append((job, outcome, reason or ""))

    if arguments.list:
        return 0
    print(
        "\n== summary"
        + ("" if arguments.cached else " (images built without the layer cache)")
    )
    result: tuple[Job, Outcome, str]
    for result in results:
        print(
            f"{result[1].value:8} {result[0].label}"
            + (f"  ({result[2]})" if result[2] else "")
        )
        not_run: list[Step] = [
            step for step in result[0].steps if step.not_run_reason is not None
        ]
        if result[1] in {Outcome.PASS, Outcome.FAIL} and not_run:
            print(
                "         steps not run here: "
                + "; ".join(f"{s.name} ({s.not_run_reason})" for s in not_run)
            )
    print(f"logs: {log_dir}")
    return 1 if any(result[1] is Outcome.FAIL for result in results) else 0


if __name__ == "__main__":
    sys.exit(main())
