SHELL := /bin/bash
.DEFAULT_GOAL := help
.NOTPARALLEL:
JOBS ?= 4
REF ?=
EXPECTED_VERSION ?=
EXPECTED_COMMIT ?=
BASE_BULLSEYE ?= debian:bullseye
BASE_BOOKWORM ?= debian:bookworm
export JOBS REF EXPECTED_VERSION EXPECTED_COMMIT BASE_BULLSEYE BASE_BOOKWORM
.PHONY: help source images image-debian11 image-debian12 build build-debian11 build-debian12 test test-debian11 test-debian12 check
help:
	@printf '%s\n' 'make source                 Fetch and lock fork source (REF=refs/tags/... or refs/heads/...)' 'make build-debian11 JOBS=4  Build Bullseye amd64' 'make build-debian12 JOBS=4  Build Bookworm amd64' 'make build JOBS=4           Build both sequentially' 'make test                   Smoke-test latest successful builds' 'make check                  Local shell syntax checks' 'make images                 Build both Docker images'
source:
	@bash scripts/prepare-source.sh
images: image-debian11 image-debian12
image-debian11: source
	@bash scripts/run.sh image bullseye
image-debian12: source
	@bash scripts/run.sh image bookworm
build: build-debian11 build-debian12
build-debian11: source image-debian11
	@bash scripts/run.sh build bullseye
build-debian12: source image-debian12
	@bash scripts/run.sh build bookworm
test: test-debian11 test-debian12
test-debian11:
	@bash scripts/run.sh test bullseye
test-debian12:
	@bash scripts/run.sh test bookworm
check:
	@for f in scripts/*.sh; do bash -n "$$f" || exit; done
	@echo 'Shell syntax OK'
.PHONY: self-test
self-test: check
	@bash scripts/self-test.sh
	@bash scripts/self-test.sh 1:10.4.42+maria~deb11
	@bash scripts/test-source.sh