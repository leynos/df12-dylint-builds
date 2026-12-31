.PHONY: help all prepare test lint ruff interrogate fmt check-fmt markdownlint matrix expected upstream yamllint actionlint

# Every uv call goes through the vendored helper, which cleans the environment,
# uses the global uv cache, runs offline first and goes online at most once. See
# https://github.com/leynos/shared-actions/tree/main/uv_gate for the contract.
UV_GATE ?= python3 scripts/uv_gate.py
PYTHON_VERSION ?= 3.13
RUFF_VERSION ?= 0.15.12
PY_SOURCES := scripts tests
MDLINT ?= markdownlint-cli2
# `make fmt` and `make check-fmt` call mdtablefix directly. `--git` selects the
# Markdown files Git tracks and `--include-untracked` adds the untracked files
# Git does not ignore, so a new document is formatted before it is staged.
# Both modes need mdtablefix 0.6.0 or later; CI pins the version at the
# install-mdtablefix step.
MDTABLEFIX ?= mdtablefix
MDTABLEFIX_SELECT = --git --include-untracked
MDTABLEFIX_RULES = --wrap --renumber --breaks --ellipsis --fences

all: check-fmt lint test ## Run every commit gate

prepare: ## Install the locked development environment, offline first
	$(UV_GATE) prepare --python $(PYTHON_VERSION) --group dev

# Serial: 148 tests, and the whole target takes 30 s in CI including the locked
# install (jobs API, run 47034136507), so xdist's worker start-up would cost more
# than it saves.
test: prepare ## Run the unit tests, property tests and workflow contracts
	$(UV_GATE) run --python $(PYTHON_VERSION) --group dev -- python -m pytest -q

lint: markdownlint ruff interrogate yamllint actionlint ## Lint Python and Markdown sources

# Interrogate scans each target recursively, subject to its default exclusions.
INTERROGATE_VERSION ?= 1.7.0
INTERROGATE_TARGETS ?= $(PY_SOURCES)
# Level 2 prints a MISSED row per undocumented definition, which the
# `interrogate` recipe below looks for: the rounded percentage alone can pass a
# lone gap.
INTERROGATE_FLAGS ?= -vv --fail-under 100
INTERROGATE ?= $(UV_GATE) tool --python $(PYTHON_VERSION) --from 'interrogate==$(INTERROGATE_VERSION)' -- interrogate

# Interrogate rounds its percentage to one decimal, so `--fail-under 100` alone
# can pass a lone gap in a large repository. This recipe also fails when `grep`
# finds a MISSED row in the report on standard output, which `-vv` or higher
# prints for each undocumented definition.
interrogate: ## Enforce complete Python docstring coverage
	@report="$$($(INTERROGATE) $(INTERROGATE_FLAGS) $(INTERROGATE_TARGETS))"; \
	  status=$$?; \
	  printf '%s\n' "$$report"; \
	  test "$$status" -eq 0 || exit "$$status"; \
	  if printf '%s\n' "$$report" | grep -q '| *MISSED *|'; then \
	    printf '%s\n' 'interrogate: undocumented definitions remain; see the MISSED rows above' >&2; \
	    exit 1; \
	  fi

ruff: ## Lint Python sources
	$(UV_GATE) tool --from ruff@$(RUFF_VERSION) -- ruff check $(PY_SOURCES)

markdownlint: ## Lint Markdown files
	$(MDLINT) "**/*.md" "#.venv"

fmt: ## Format Python sources
	$(UV_GATE) tool --from ruff@$(RUFF_VERSION) -- ruff format $(PY_SOURCES)
	$(UV_GATE) tool --from ruff@$(RUFF_VERSION) -- ruff check --fix $(PY_SOURCES)
	$(MDTABLEFIX) --in-place $(MDTABLEFIX_SELECT) $(MDTABLEFIX_RULES)
	@unset FORCE_COLOR; $(MDLINT) --fix "**/*.md"

check-fmt: ## Verify Python formatting
	$(UV_GATE) tool --from ruff@$(RUFF_VERSION) -- ruff format --check $(PY_SOURCES)
	$(MDTABLEFIX) --check $(MDTABLEFIX_SELECT) $(MDTABLEFIX_RULES)

matrix: ## Print the release build matrix derived from dylint.toml
	python3 scripts/matrix.py matrix

expected: ## Print the asset names a release must publish
	python3 scripts/package.py expected

upstream: ## Download and check upstream's archives and sidecars
	python3 scripts/verify_upstream.py --work-dir upstream-dist

help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*?##' $(MAKEFILE_LIST) | \
	awk 'BEGIN {FS=":"; printf "Available targets:\n"} {printf "  %-16s %s\n", $$1, $$2}'

YAMLLINT ?= yamllint
ACTIONLINT ?= actionlint

# yamllint reads `.yamllint.yml`, which extends `.yamllint-estate.yml`, and
# resolves that path against the working directory, so it runs from the root.
yamllint: ## Lint every tracked YAML file strictly
	git ls-files --cached -- '*.yml' '*.yaml' >/dev/null
	git ls-files -z '*.yml' '*.yaml' | xargs -0 -r $(YAMLLINT) --strict --

actionlint: ## Lint the GitHub Actions workflows, including their shell scripts
	$(ACTIONLINT)
