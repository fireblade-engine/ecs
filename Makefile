UNAME_S := $(shell uname -s)
SWIFT_FLAGS ?= --disable-sandbox
SWIFT_PACKAGE_VERSION := $(shell swift package tools-version)

ifdef GEMINI_CLI
XCS_FORMATTER = 2>&1 | mint run xcsift -w -W -c -f toon
endif

# Repository name on GitHub Pages
REPO_NAME ?= ecs
# Subdirectory for versioned documentation (e.g., main, 1.0.0)
DOCS_VERSION_PATH ?= main

# The full base path for hosting
HOSTING_BASE_PATH ?= $(REPO_NAME)/$(DOCS_VERSION_PATH)

.PHONY: setup lint lint-fix test test-coverage testReadme build-debug build-release docs docs-preview docs-generate docs-generate-all docs-coverage docs-check-coverage docs-check-links preview-analysis-docs generate-docs-githubpages pre-commit clean benchmark benchmark-compare benchmark-report test-benchmarks test-benchmark-scripts release-check check-release-report macro-programs-from-source

# --- Setup ---

setup:
	@which -s brew || /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/master/install.sh)"
	@brew update
	@echo "Detected Package Swift Version: $(SWIFT_PACKAGE_VERSION)"
	@which mint > /dev/null || (echo "Mint not found. Installing via Homebrew..." && brew install mint)
	mint bootstrap
	swift package resolve $(SWIFT_FLAGS)

# --- Quality Assurance ---

# Linter invocations; CI overrides them with prebuilt binaries (Mint has no Linux release).
SWIFTLINT ?= mint run swiftlint
SWIFTFORMAT ?= mint run swiftformat

lint:
	$(SWIFTLINT) lint --quiet Sources/ Tests/
	$(SWIFTFORMAT) --lint --config .swiftformat --swiftversion $(SWIFT_PACKAGE_VERSION) Sources/ Tests/

lint-fix:
	$(SWIFTFORMAT) --swiftversion $(SWIFT_PACKAGE_VERSION) --config .swiftformat Sources/ Tests/
	$(SWIFTLINT) --fix --config .swiftlint.yml --quiet Sources/ Tests/

# Run tests
test:
	swift test $(SWIFT_FLAGS) --parallel --enable-code-coverage -Xswiftc -warnings-as-errors $(XCS_FORMATTER)

test-coverage:
	$(MAKE) test
	@XCTEST_PATH=$$(find .build -name "*.xctest" | grep "FirebladeECS" | head -n 1); \
	if [ -z "$$XCTEST_PATH" ]; then \
		echo "Could not find .xctest bundle"; \
		exit 1; \
	fi; \
	if [ "$(UNAME_S)" = "Darwin" ]; then \
		BINARY_PATH=$$(find "$$XCTEST_PATH" -type f -perm +111 | grep -v "CodeResources" | head -n 1); \
	else \
		BINARY_PATH="$$XCTEST_PATH/FirebladeECSPackageTests"; \
	fi; \
	xcrun llvm-cov report \
		"$$BINARY_PATH" \
		-instr-profile=.build/debug/codecov/default.profdata \
		-ignore-filename-regex=".build|Tests"

# Test links in README
# requires <https://github.com/tcort/markdown-link-check>
testReadme:
	markdown-link-check -p -v ./README.md

# --- Build ---

build-debug:
	swift build -c debug $(XCS_FORMATTER)

build-release:
	swift build -c release --skip-update $(XCS_FORMATTER)

# Builds the macro program FirebladeECSMacrosImpl and packs it for a release: .build/macro-programs/<host>/ holds the
# program for `-load-plugin-executable` (trait PrebuiltMacroProgram), .build/macro-programs/assets/ the release asset
# <program>-<version>-<host> with its sha256. VERSION defaults to the nearest tag. SwiftPM cannot build a macro target by
# name (it finds a host and a target variant), so this builds the product that uses it; the Swift runtime is linked in.
MACRO_PROGRAM = FirebladeECSMacrosImpl
MACRO_PROGRAM_HOST ?= $(shell uname -s | tr '[:upper:]' '[:lower:]')-$(shell uname -m)
MACRO_PROGRAM_EXE = $(if $(filter Windows_NT,$(OS)),.exe)
VERSION ?= $(shell git describe --tags --always 2>/dev/null || echo dev)
MACRO_PROGRAM_ASSET = $(MACRO_PROGRAM)-$(VERSION)-$(MACRO_PROGRAM_HOST)$(MACRO_PROGRAM_EXE)

macro-programs-from-source:
	swift build $(SWIFT_FLAGS) -c release --product FirebladeECSMacros --static-swift-stdlib $(XCS_FORMATTER)
	mkdir -p .build/macro-programs/$(MACRO_PROGRAM_HOST) .build/macro-programs/assets
	cp "$$(swift build $(SWIFT_FLAGS) -c release --show-bin-path)/$(MACRO_PROGRAM)$(MACRO_PROGRAM_EXE)" .build/macro-programs/$(MACRO_PROGRAM_HOST)/
	cp .build/macro-programs/$(MACRO_PROGRAM_HOST)/$(MACRO_PROGRAM)$(MACRO_PROGRAM_EXE) .build/macro-programs/assets/$(MACRO_PROGRAM_ASSET)
	cd .build/macro-programs/assets && shasum -a 256 $(MACRO_PROGRAM_ASSET) > $(MACRO_PROGRAM_ASSET).sha256

# --- Documentation ---

docs: docs-generate

docs-preview:
	swift package --disable-sandbox preview-documentation --target FirebladeECS

docs-generate:
	./Scripts/sync-documentation.sh

docs-backfill-tags:
	./Scripts/backfill-doc-tags.sh

DOCS_COVERAGE_THRESHOLD ?= 95

# Documented targets; FirebladeFSM is the optional state machine product.
DOCS_TARGETS ?= FirebladeECS FirebladeFSM

docs-coverage: docs-check-coverage

docs-check-coverage:
	for target in $(DOCS_TARGETS); do \
		swift package --disable-sandbox generate-documentation --target $$target --experimental-documentation-coverage --coverage-summary-level brief $(XCS_FORMATTER) || exit 1; \
	done

docs-coverage-detailed:
	for target in $(DOCS_TARGETS); do \
		swift package --disable-sandbox generate-documentation --target $$target --experimental-documentation-coverage --coverage-summary-level detailed $(XCS_FORMATTER) || exit 1; \
	done

docs-check-links:
	for target in $(DOCS_TARGETS); do \
		swift package --disable-sandbox generate-documentation --target $$target --analyze --warnings-as-errors $(XCS_FORMATTER) || exit 1; \
	done

# Preview DocC documentation with analysis/warnings and overview of coverage
preview-analysis-docs:
	swift package --disable-sandbox preview-documentation --target FirebladeECS --analyze --experimental-documentation-coverage --level brief

# Generates documentation pages suitable to push/host on github pages (or another static site)
# Expected location, if set up, would be:
#   https://fireblade-engine.github.io/ecs/ -> https://fireblade-engine.github.io/ecs/main/documentation/firebladeecs/
generate-docs-githubpages:
	DOCC_JSON_PRETTYPRINT=YES \
	swift package \
	--allow-writing-to-directory ./docs \
	generate-documentation \
	--fallback-bundle-identifier com.github.fireblade-engine.FirebladeECS \
	--target FirebladeECS \
	--output-path ./docs \
	--transform-for-static-hosting \
	--hosting-base-path '$(REPO_NAME)'

# --- Benchmarks ---

BENCHMARK_FILTER ?=
REPORT_DIR ?= Benchmarks/Results/report
REPORT_BASELINE ?=
REPORT_TITLE ?=
REPORT_OVERWRITE ?=
REPORT_TOOL = Benchmarks/.build/release/ECSBenchmarkReportCLI
# User-supplied values reach the recipes through the environment, never pasted into the shell text, so quotes, backticks
# and `$(...)` in a filter or title are data. (Make still expands a `$` on the make command line: write `$$`.)
export RELEASE_FROM RELEASE_TO RELEASE_VERSION REFS BENCHMARK_FILTER REPLICATES SEED REPORT_DIR RESULTS REPORT_BASELINE REPORT_TITLE

# Runtime benchmarks live in a separate package (Benchmarks/) so the benchmark dependency stays out of FirebladeECS.
benchmark:
	cd Benchmarks && swift package benchmark --target ECSBenchmark

# An entry may be <ref>:<label> (REFS=1.4.3,main:2.0.0) to record a release version label before its tag exists.
# Measures the shared compatibility suite at each committed ref (comma-separated tags, branches or SHAs) in isolated
# snapshots and saves one validated result file per ref under Benchmarks/Results/<UTC timestamp>/.
# REPLICATES=k (default 1) builds each ref once and runs k interleaved rounds in a seeded shuffled order (SEED=n, random and
# recorded by default), one result file per replicate.
# Without BENCHMARK_FILTER only 16 entities of every workload plus entity.create.no-entities (scale 0) run; BENCHMARK_FILTER='.*' selects everything.
benchmark-compare:
	@if [ -z "$$REFS" ]; then printf 'Set REFS to comma-separated Git refs, for example: make benchmark-compare REFS=1.4.3,main\n' >&2; exit 2; fi
	./Scripts/benchmark-run-refs.sh --refs "$$REFS" $(if $(BENCHMARK_FILTER),--filter "$$BENCHMARK_FILTER") $(if $(REPLICATES),--replicates "$$REPLICATES") $(if $(SEED),--seed "$$SEED") $(if $(ALLOW_STALE_REFS),--allow-stale-refs)

# Renders the report directory (BenchmarkReport.html and BenchmarkReport.manifest.json) from saved result files only (at least two); it never runs benchmarks.
benchmark-report:
	@if [ -z "$$RESULTS" ]; then printf 'Set RESULTS to saved result files, for example: make benchmark-report RESULTS="a.json b.json"\n' >&2; exit 2; fi
	swift build --package-path Benchmarks -c release --product ECSBenchmarkReportCLI $(SWIFT_FLAGS)
	$(REPORT_TOOL) $$RESULTS --output-dir "$$REPORT_DIR" $(if $(REPORT_BASELINE),--baseline "$$REPORT_BASELINE") $(if $(REPORT_TITLE),--title "$$REPORT_TITLE") $(if $(REPORT_OVERWRITE),--overwrite)

# Fails unless Sources (DocC catalogs excluded), Package.swift and Package.resolved are identical between the measured ref
# (RELEASE_FROM) and the release candidate (RELEASE_TO, default HEAD), so a release tag only carries code that was benchmarked.
release-check:
	@if [ -z "$$RELEASE_FROM" ]; then printf 'Set RELEASE_FROM to the measured ref, for example: make release-check RELEASE_FROM=<measured-sha> RELEASE_TO=<merge-commit>\n' >&2; exit 2; fi
	./Scripts/release-check.sh "$$RELEASE_FROM" "$${RELEASE_TO:-HEAD}"

# Strict pre-tag check of a dedicated benchmark release: the committed report and its manifest must exist, agree and carry a
# ref labelled RELEASE_VERSION, and the code at that measured commit must equal RELEASE_TO (default HEAD). CI applies the same
# check to tag pushes, but only when the manifest names the tag (see Scripts/stage-benchmark-report.sh).
check-release-report:
	@if [ -z "$$RELEASE_VERSION" ]; then printf 'Set RELEASE_VERSION to the release version, for example: make check-release-report RELEASE_VERSION=2.0.0 RELEASE_TO=<merge-commit>\n' >&2; exit 2; fi
	./Scripts/check-release-report.sh "$$RELEASE_VERSION" "$${RELEASE_TO:-HEAD}"

test-benchmarks:
	cd Benchmarks && swift test $(SWIFT_FLAGS)

test-benchmark-scripts:
	./Tests/benchmark-snapshot-tests.sh
	./Tests/benchmark-run-refs-tests.sh
	./Tests/release-check-tests.sh
	./Tests/check-release-report-tests.sh
	./Tests/publish-gh-pages-tests.sh
	./Tests/sync-documentation-tests.sh

# --- Workflows ---

pre-commit: lint-fix test

# --- Cleanup ---

clean:
	swift package clean
	rm -rdf .build
	rm -rdf .swiftpm