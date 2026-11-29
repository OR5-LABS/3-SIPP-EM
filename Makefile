# ============================================================================
# 3-SIPP-EM Top-Level Makefile (matching 3-SIPP-ES structure)
# ============================================================================

SHELL := /usr/bin/env bash
PYTHON ?= python3

.PHONY: formal all sim debug rvfi matmul isa arch test bench clean help cocotb rand-cosim coverage

all: sim

sim:
	./build.sh

debug:
	./run_debug.sh

rvfi:
	./run_rvfi.sh

matmul:
	./run_matmul.sh

isa:
	./run_isa.sh

arch:
	$(MAKE) -C arch-test test

test:
	./run_tests.sh

bench:
	cd coremark && ./run_coremark.sh
	cd dhrystone && ./run_dhrystone.sh

clean:
	rm -rf arch-test/build sim build/test-logs build/isa programs/build \
	       coremark/src/*.elf coremark/src/*.bin coremark/src/*.hex coremark/src/*.log \
	       dhrystone/src/*.elf dhrystone/src/*.bin dhrystone/src/*.hex dhrystone/src/*.log

help:
	@echo "3-SIPP-EM Build System"
	@echo "Targets:"
	@echo "  make sim        - Run baseline AI/ML smoke test in Verilator"
	@echo "  make debug      - Run RISC-V Debug-Module check (positive + negative)"
	@echo "  make rvfi       - Run RISC-V Formal Interface check (positive + negative)"
	@echo "  make matmul     - Run 4x4 matrix-tile directed test"
	@echo "  make isa        - Run official RISC-V ISA test suites (rv32ui, rv32um, rv32ua, rv32uc, rv32mi, local)"
	@echo "  make arch       - Run the official RISC-V Architecture Test suite (riscv-arch-test 2.7.4)"
	@echo "  make test       - Run regression test runner against tests/expected.txt"
	@echo "  make bench      - Run CoreMark and Dhrystone 2.1 benchmarks"
	@echo "  make clean      - Remove build and simulation artifacts"

formal:
	chmod +x formal/run_formal.sh && ./formal/run_formal.sh

cocotb:
	mkdir -p sim
	$(MAKE) -C dv/cocotb VLT_VERSION=5.049

rand-cosim:
	python3 dv/riscv_dv/gen_and_cosim.py --seeds 5

coverage:
	./tests/run_coverage.sh

