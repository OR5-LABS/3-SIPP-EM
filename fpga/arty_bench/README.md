# 3-SIPP-EM benchmarks on the Digilent Arty A7-100T

A minimal SoC (rising-edge block RAM, cycle counter, UART) around the core in this repository.

```bash
./bench.sh -f 60            # CoreMark: firmware, bitstream, program, capture the board's report
./bench.sh -b dhrystone     # Dhrystone 2.1
./bench.sh -b accel         # int8 matrix multiply with and without the custom instructions

sw/build.sh coremark -n 10 -o build/cm.mem && ./sim.sh build/cm.mem    # same SoC in Verilator, no board
```

`bench.sh` needs Vivado and `riscv-none-elf-gcc` on `PATH` and the board on USB. It stops if timing is not met.
`bench.sh` builds `rv32im` firmware. The `rv32imac` score needs the steps one by one:

```bash
mkdir -p build/imac && sw/build.sh coremark -f 110 -a rv32imac_zicsr -o build/imac/cm.mem
vivado -mode batch -source scripts/build.tcl -tclargs "$PWD/build/imac/cm.mem" 110 "$PWD/build/imac"
./board.sh build/imac/core.bit build/imac/report.txt
```

Clocks: 40 to 120 MHz in steps of 5.

The CoreMark sources (`core_*.c`, `coremark.h`) are the unmodified EEMBC files; the build checks their MD5 sums.
Only `sw/coremark/port/` is ours. CoreMark is (c) EEMBC; see [LICENSE.md](sw/coremark/LICENSE.md).
