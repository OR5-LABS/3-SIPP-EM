/* 3-SIPP-EM adaptation of riscv-tests env/p/link.ld: code and data are linked
   contiguously at 0x8000_0000, the base of the unified 64 KB RAM modelled by
   tb/tb_three_sipp_em_isa.sv, which is also the core's reset vector in that harness
   (three_sipp_em_core is instantiated there with RESET_PC = 0x8000_0000). */
OUTPUT_ARCH( "riscv" )
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text.init : { *(.text.init) }
  . = ALIGN(0x1000);
  .tohost : { *(.tohost) }
  . = ALIGN(0x1000);
  .text : { *(.text) *(.text.*) }
  . = ALIGN(0x1000);
  .rodata : { *(.rodata) *(.rodata.*) *(.srodata*) }
  . = ALIGN(0x10);
  .data : { *(.data) *(.data.*) *(.sdata*) *(.sdata.*) }
  .bss : { *(.bss) *(.bss.*) *(.sbss*) *(COMMON) }
  _end = .;
}
