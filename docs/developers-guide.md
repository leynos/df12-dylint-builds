# Developers' guide

## Prerequisites

| Tool                | Version            | Why                                            |
| ------------------- | ------------------ | ---------------------------------------------- |
| Python              | 3.12 or newer      | `scripts/` targets 3.12; the gates run on 3.13 |
| `uv`                | any recent release | runs the helper, the tests, and Ruff           |
| `make`              | any                | the gates are Makefile targets                 |
| `markdownlint-cli2` | 0.20 or newer      | the Markdown gate                              |
| Ruff                | 0.15.12            | pinned in the Makefile as `RUFF_VERSION`       |

No Rust toolchain is needed to develop here. Dylint is built on the release
runners, never locally.

Install `uv` and `markdownlint-cli2` by whatever means the system prefers, then:

```console
make all
```

Every `uv` call goes through `scripts/uv_gate.py`, a vendored copy of the
helper in
[shared-actions](https://github.com/leynos/shared-actions/tree/main/uv_gate).
It cleans the environment, uses the global uv cache, runs offline first, and
goes online at most once, only when uv proves that a file is missing from the
cache. Do not edit it: the concordat `uv-gate-baseline` rule compares its
digest with the canonical file's. `make prepare` installs the locked `dev`
dependency group (pytest, PyYAML and Hypothesis, with the bounds in
`pyproject.toml`) and `make test` depends on it. Run `uv lock` manually to
change `uv.lock`; the gates never do. Ruff is run as a pinned tool at
`RUFF_VERSION`, so a different Ruff on the PATH does not change the verdict.
Either tool can be overridden for a one-off run with
`make MDLINT=... markdownlint` or `make RUFF_VERSION=... ruff`.

The Markdown gate is the one place where a green local run is not proof: CI
runs a newer markdownlint than most hosts have, and the two disagree about
consecutive blank lines.

## Layout

| Path                         | Purpose                                                                |
| ---------------------------- | ---------------------------------------------------------------------- |
| `dylint.toml`                | The single source of truth: version, commit, targets, runners, formats |
| `scripts/dylint_config.py`   | Parses and validates the configuration, derives every name             |
| `scripts/matrix.py`          | Prints the build matrix, the pinned facts and validates a tag          |
| `scripts/package.py`         | Packages, verifies and audits archives and sidecars                    |
| `scripts/verify_upstream.py` | Downloads upstream's archives and checks them the same way             |
| `scripts/audit_draft.py`     | Reads a draft release's assets back from GitHub for the audit          |
| `tests/`                     | Unit tests, property tests and the workflow contracts                  |

## Errors

Both command lines handle exactly two exception types, `ConfigError` and
`PackagingError`, and turn them into an `error: ...` line and exit status 1.
Anything else reaches the runner as a traceback, which names a Python frame
rather than the asset that failed.

Every boundary that reads something therefore converts what the library raises.
`_reading` in `scripts/package.py` wraps the filesystem and archive calls, so a
truncated tarball, an unreadable sidecar or a file that is not a zip is
reported as `<name>: could not read ...`. `smoke_test` converts both a binary
that will not start and one that does not finish inside `SMOKE_TIMEOUT`.
`download` converts a destination it cannot write, which the retry loop must
not treat as a transient network failure.

A new function that opens a file, reads an archive or spawns a process needs
the same treatment and a test that proves it, or the release fails with a
traceback instead of a diagnosis.

## Commit gates

```console
make all
```

That runs, in order, `make check-fmt`, `make lint` (ruff, markdownlint-cli2 and
the `interrogate` docstring gate, which needs 100 per cent coverage of
`scripts` and `tests`) and `make test`. Run them sequentially, never in
parallel, and read the whole output rather than the tail: a clean summary from
one tool can sit above another tool's failure.

`make lint` also runs `yamllint --strict` over every tracked YAML file and
`actionlint` over the workflows. Put yamllint 1.38.0
(`uv tool install 'yamllint==1.38.0'`), actionlint 1.7.12 and ShellCheck on
`PATH`.

`make fmt` fixes formatting and the lint findings that are auto-fixable.

## Adding or changing a target

Edit `dylint.toml` and nothing else. The matrix, the archive names, the
expected asset set and the contracts all follow. The configuration refuses:

- a target that upstream already publishes, so this repository cannot
  shadow an upstream asset
- a tag that disagrees with the configured version
- an archive format other than `tar.gz` or `zip`
- a version that is not `MAJOR.MINOR.PATCH`, or a commit that is not 40 hex

The executable suffix is derived from the target triple rather than configured,
so a Windows target cannot be declared without `.exe`.

Each matrix leg must name a runner of the target's own architecture, because
the build verifies each archive by extracting it and running the binary. A
contract enforces that; cross-compiling would need a different verification
story.

## Moving to a new upstream release

1. Read the new version from crates.io and the tag from upstream's releases.
2. Resolve the tag to a commit:
   `gh api repos/trailofbits/dylint/git/ref/tags/vX.Y.Z --jq .object.sha`.
3. Update `version`, `tag` and `commit` in `dylint.toml`.
4. Check whether upstream has started building either target published
   here. If it has, remove it; the configuration refuses the overlap anyway.
5. `make all`, commit, merge, then push `vX.Y.Z+build.1`.

## Where CI runs

The two `ci.yml` jobs select their runner by expression rather than by a label:

```yaml
runs-on: >-
  ${{ (github.event.pull_request.head.repo.fork
  || github.event.pull_request.user.login == 'dependabot[bot]'
  || vars.UBICLOUD_RUNNERS == 'off')
  && 'ubuntu-latest' || 'ubicloud-standard-2' }}
```

The table shows the runners while the repository variable `UBICLOUD_RUNNERS` is
unset. Setting it to `off` sends both jobs to `ubuntu-latest` for every event.

| Event                               | Runner                |
| :---------------------------------- | :-------------------- |
| A pull request from a fork          | `ubuntu-latest`       |
| A pull request Dependabot opened    | `ubuntu-latest`       |
| A pull request from this repository | `ubicloud-standard-2` |
| A `workflow_dispatch`               | `ubicloud-standard-2` |

A fork cannot obtain an Ubicloud runner, so a bare Ubicloud label leaves the
job unschedulable and the pull request waiting on a check that never starts.
This repository is public, so that is not a hypothetical.

A pull request Dependabot opened also takes the hosted arm: hosted minutes cost
nothing on a public repository, and Dependabot opens many pull requests. The
expression tests the pull request's author, not `github.actor`, because the
actor is whoever triggered the run, so a person pushing to a Dependabot branch
would flip the runner. A Dependabot pull request therefore builds cold on the
hosted pool.

The last row is the one worth stating. A dispatch sets no `pull_request`
context at all, so the field is absent rather than false; a missing property is
falsy in a GitHub Actions expression, so it takes the Ubicloud arm unless the
variable is `off`.

Keep the continuation at the opening line's indent. A more-indented
continuation in a folded scalar keeps its line break, which puts a newline
inside the expression. GitHub evaluates the broken value anyway and the job
still lands on the right runner, so a green run is no evidence that it is
written correctly; a contract reads the parsed document instead.

The release workflow's placement is unchanged. Four tag lanes name a
GitHub-hosted label outright, `build` takes its label from the matrix and
`verify-upstream` from a `prepare` output, and both of those trace back to
`dylint.toml`. Moving any of them is a placement decision and belongs in a
change of its own.

## The workflow contracts

`tests/test_workflow_contracts.py` asserts the mechanisms the release relies
on, not the prose around them: the exact `run:` command, the `uses:` pin, the
runner label, the job dependencies. An assertion that merely finds an
identifier would be satisfied by the comment above a deleted line.

Every contract's doc comment records a mutation that was applied once and made
it fail. A new contract earns the same treatment: change the line it protects,
watch the test fail, restore, and write the mutation down.

Mutating a source file and reverting it calls for clearing
`scripts/__pycache__` and `tests/__pycache__` first. Python validates cached
bytecode on the source's size and modification time to the second, so an edit
of the same length that is reverted within a second is not noticed.

## Running things by hand

```console
make matrix     # the release build matrix as JSON
make expected   # every asset name a release must publish
make upstream   # download upstream's archives and check them
```

`python3 scripts/package.py pack --target <triple> --source-dir <dir>
--out-dir dist`
packages a directory of built binaries, and
`python3 scripts/package.py verify --dist dist --target <triple>` extracts each
archive and runs the binary inside it.

## The release workflow

Triggered by a `v*` tag push. In order:

1. `prepare` validates the tag against `dylint.toml` and emits the matrix
   and the pinned upstream facts.
2. `create-release` opens a draft, refusing to touch a release that has
   already been published.
3. `build` runs once per target: checks out dylint at the pinned commit,
   builds both binaries with upstream's command, packages, verifies by running
   each binary, and uploads.
4. `verify-upstream` downloads upstream's Linux archives and checks their
   sidecars and layout with the same code, proving format parity.
5. `audit` downloads every draft asset afresh and checks the set, the
   sidecars and the layout. It runs on Linux and so cannot execute the
   binaries; that has already happened on each build leg.
6. `publish` clears the draft flag.

### Permissions and the draft

The workflow defaults to `contents: read`. Four jobs raise it to
`contents: write`: `create-release`, `build`, `audit` and `publish`.

`audit` is the surprising one because it only reads. A draft release is visible
only to a token with push access, so with `contents: read` the API reports a
draft that plainly exists as not found, and the audit fails having checked
nothing. Run 34208473988 lost a release to this: both build legs succeeded and
uploaded all twelve assets, and the audit could not see the draft holding them.

A contract asserts the audit job's permission for that reason, and a second
asserts that the set of jobs holding write is exactly those four, so the grant
cannot spread to `prepare` or `verify-upstream`, neither of which touches the
release.

The grant is necessary and not sufficient. `gh` and this repository's own
reader both take their credentials from the environment, so a job holding
`contents: write` whose download step is handed no `GH_TOKEN` fails exactly as
the unprivileged run did. A third contract therefore asserts that the step
reading the draft carries `GH_TOKEN` and `GH_REPO`, and it is proved by
deleting each from that step rather than from the first one in the file.

### Reading the draft back

`scripts/audit_draft.py` performs the read. It looks the release up by tag,
then downloads each asset with the token, reusing `verify_upstream.download` so
the retry, the backoff and the refusal to write a truncated body are the same
code in both places. The lookup retries too, on the same statuses and on 404: a
single 500 from the API otherwise failed the release outright, and the asset
retry never ran, because there was no release to take assets from.

It replaced a `for` loop with a conditional and a `sleep`, written inline in
the workflow's `run` block, and the reason is not tidiness. Every decision in
that step was one only a release could execute: whether a status is worth
another attempt, what a 403 means as against a 503, whether a short body may be
written out, and what an empty release means. `tests/test_audit_draft.py`
drives each against a local server standing in for the API, including the 404
that a draft returns to a token without push access, which is the failure the
permission change exists to prevent. A contract keeps the step to a single
command, so the loop cannot come back.

Three of its decisions are worth stating outright. A 404 is reported as the
under-privileged-token case because the API answers the same way for a release
that does not exist and for a draft the token cannot see, and only one of those
has ever happened here. It is nonetheless retried first: the workflow creates
the draft in `create-release` and reads it back in `audit`, so the first read
can precede GitHub's own consistency. An invisible draft still fails, after
four attempts and three sleeps of 5, 10 and 15 seconds. A release carrying no
assets is a failure rather than a clean result: an audit over an empty
directory passes every check it is given, which is indistinguishable from
success and is the outcome the audit exists to prevent.

### What the reader is made of, and what it measures

The reader is split along the line between deciding and doing, because a query
that opens a socket cannot be exercised without one. `release_url` builds the
lookup address and `release_from_payload` decides what a decoded body is; both
are pure, and both are called directly in tests that inject a transport which
fails if anything asks it to read. `release_for_tag` is the fallible boundary
that composes them with the network. `asset_target` holds the containment rule
for an asset name, which arrives from GitHub rather than from this repository,
and it is public so the rule can be generated against rather than sampled by
hand: Hypothesis draws traversal buried under real-looking directories,
absolute names, and ordinary names that must be accepted.

The transport, the sleeper between retries and the clock all travel on the
`Api` value. A test therefore asserts the backoff schedule by reading it back
rather than serving it out, and asserts a latency bucket without waiting for
one.

Both reads use those seams, not only the lookup. `Transport`, `Sleeper` and the
default `urlopen_bytes` live in `scripts/verify_upstream.py`, which owns the
downloading, and the three travel together on a `Reader` beside the retry
policy, for the reason `Retry` groups its own pair. `download` takes one, and
`Api.reader` composes the three the caller is holding, so an asset's retries
are exercised against a table and a recorded schedule rather than a socket and
a real wait. `urlopen_bytes` is the only place in either script that opens one.

The reader emits metrics on standard output, one per line, prefixed
`metric audit-draft.`. Maintainers read them in the `audit` job's log in the
release workflow run; nothing is written anywhere else, because the script runs
once per release and leaves nothing behind.

| Metric                    | Values                                                                            |
| ------------------------- | --------------------------------------------------------------------------------- |
| `release-lookup.outcome`  | `ok`, `retryable-status`, `permanent-status`, `not-json`, `transport-error`       |
| `release-lookup.attempts` | `1` to the retry policy's limit                                                   |
| `release-lookup.latency`  | `under-1s`, `under-5s`, `under-30s`, `under-120s`, `over-120s`                    |
| `release-payload.outcome` | `ok`, `not-a-release`                                                             |
| `asset-download.outcome`  | `ok`, `destination-unwritable`, `no-assets`, `rejected-asset`, `asset-unreadable` |
| `asset-download.written`  | how many assets arrived                                                           |
| `asset-download.latency`  | as `release-lookup.latency`                                                       |

Every value is drawn from a closed set or is a count, and a test asserts that
no metric line carries the token, the API address or an asset name. Both rules
matter: a token in a workflow log is a leak, and a raw duration or a URL as a
metric value makes every run its own series, so the failure rate that matters
is spread across all of them and countable in none.

The lookup's outcome is reported from a `finally`, so the runs that failed are
counted alongside the ones that succeeded. A retry rate read only from
successes says nothing about the failures the retry did not prevent. The
payload check is reported separately from the lookup because no retry would
change its answer, and folding a permanent failure into the series read for
transient ones is how a persistent defect comes to look like noise.

### When a release fails

Two cases, and they are not the same.

If the workflow is right and a job failed for a transient reason, re-run the
failed jobs. `create-release` resumes a draft left by an earlier run of the
same tag, and refuses a tag that is already published, so a retry cannot alter
what a consumer has already seen.

If the workflow itself is wrong, the tag cannot be re-run. A re-run uses the
workflow file as it was at that tag, so it will fail the same way. Fix the
workflow, merge it, and push the next build number. **This is what the build
number is for.** It distinguishes a repackaging of the same upstream release
from a new upstream release, so a broken run costs a build number rather than a
version.

`v6.0.4+build.1` is the worked example. Both legs built and uploaded all twelve
assets, the audit could not see the draft, and the fix was a change to the
workflow. It was abandoned in favour of `v6.0.4+build.2`, and its draft release
and tag were deleted so that the only tag in the repository is one that
published.

Never delete or re-push a tag whose release was published. Consumers pin the
digests in its sidecars, and a published release is immutable by design; the
draft of a failed run is the only thing that may be discarded.

## Mutation testing

`.github/workflows/mutation-testing.yml` runs mutmut daily over what changed,
and over everything when started by hand, through the shared `shared-actions`
workflow. It is informational: a surviving mutant points at a test gap and
blocks nothing.
