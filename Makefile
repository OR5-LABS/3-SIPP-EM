# ============================================================================
# 3-SIPP-EM Top-Level Makefile (matching 3-SIPP-ES structure)
# ============================================================================

SHELL := /usr/bin/env bash
PYTHON ?= python3

.PHONY: formal all sim debug rvfi matmul test clean help

all: sim

sim:
	./build.sh

debug:
	./run_debug.sh

rvfi:
	./run_rvfi.sh

matmul:
	./run_matmul.sh

test:
	./run_tests.sh

clean:
	rm -rf sim build/test-logs programs/build

help:
	@echo "3-SIPP-EM Build System"
	@echo "Targets:"
	@echo "  make sim        - Run baseline AI/ML smoke test in Verilator"
	@echo "  make debug      - Run RISC-V Debug-Module check (positive + negative)"
	@echo "  make rvfi       - Run RISC-V Formal Interface check (positive + negative)"
	@echo "  make matmul     - Run 4x4 matrix-tile directed test"
	@echo "  make test       - Run regression test runner against tests/expected.txt"
	@echo "  make clean      - Remove build and simulation artifacts"

formal:
	./formal/run_formal.sh
