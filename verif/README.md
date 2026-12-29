# Certification tests for 3-SIPP-EM

Runs the RISC-V Architectural Certification Tests on the RTL in simulation. The tests check
themselves; their expected values come from the Sail reference model. They are directed tests,
not a full verification. Results are in `results/`, each with the commit it belongs to.

| Path | Purpose |
|---|---|
| `tb/` | The core with a synchronous 16 MB RAM and test devices, an ELF loader and an instruction trace |
| `act/mkconfig.py` | Describes the core to the test suite: the list of its architectural choices |
| `act/run.sh` | Runs every compiled test and counts the results |

The suite itself is not copied here. Needed: riscv-arch-test
`ff048d2af0f435591255c37d2cd07a2f4b2b7c26` with its Python packages in an active virtual
environment, the Sail RISC-V model 0.17.1, GCC 15 and Verilator. `$W` is a work directory on a
file system that can execute files, `$ACT` the riscv-arch-test checkout.

```bash
verif/tb/build.sh . $W/vt
python3 verif/act/mkconfig.py $ACT $W/cfg <gcc prefix> <sail_riscv_sim>
(cd $ACT && CONFIG_FILES=$W/cfg/test_config.yaml WORKDIR=$W/actwork make)
verif/act/run.sh $W/vt/obj/vtop $W/actwork/sipp-em3/elfs $W/results
```

## Random programs against Spike

`spike/` runs random programs on the RTL and on Spike (linked as a library) at the same time. Spike executes
everything except the custom-0 instructions; those are executed by `emref.h`, written from the instruction list.
Compared for every instruction: address, encoding, trap, destination register, stored words, the RVFI report,
`mstatus`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `minstret` and the matrix accumulator. Differences that
the specification allows are listed in `core.h`; each is counted and printed.

Needed: Spike `7d673bd` built from source (`$S` source, `$B` build directory).

```bash
verif/spike/build.sh $S $B $W/spike . ""                  # "-GCOMPACT=1" for the compact configuration
$W/spike/sim <first seed> <seeds> <instructions per seed>
```
