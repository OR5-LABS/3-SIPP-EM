// ============================================================================
// tb_three_sipp_em_isa.sv — harness for the OFFICIAL riscv-tests ISA suites.
//
//   vvp sim/tb_three_sipp_em_isa +HEX=<image.hex> [+MAXCYC=<n>] [+TRACE=1]
//
// The riscv-tests images mix code and data in one contiguous region (the test
// body branches into .data for its expected values), so unlike three_sipp_em_soc —
// which has separate IMEM and DRAM — this harness gives three_sipp_em_core a single
// unified 64 KB read/write RAM at 0x8000_0000. The core is the unmodified
// rtl/three_sipp_em_core.sv, instantiated with RESET_PC = 0x8000_0000 so it starts at
// the base of that RAM (the address third_party/compliance/env_p/link.ld
// links the image at).
//
// Verdict, driven by the env_p RVTEST_PASS / RVTEST_FAIL macros, which store
// TESTNUM to the tohost register at 0x2000_0000:
//   tohost == 1                 -> ISA: PASS
//   tohost == (testnum << 1)|1  -> ISA: FAIL (testnum N)
//   tohost  & 1337              -> ISA: FAIL (unexpected trap)
//   no tohost write in MAXCYC   -> ISA: TIMEOUT
// ============================================================================
`timescale 1ns/1ps
`include "three_sipp_esr_pkg.sv"

module tb_three_sipp_em_isa;
  localparam int unsigned RAM_WORDS = 16384;                 // 64 KB
  localparam logic [31:0] BASE      = 32'h8000_0000;
  localparam logic [31:0] TOHOST    = 32'h2000_0000;
  localparam int          AW        = $clog2(RAM_WORDS);

  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;

  logic [31:0] ram [0:RAM_WORDS-1];

  logic [31:0] imem_addr, imem_rdata;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic        dmem_re, dmem_we;
  logic [3:0]  dmem_be;
  logic        rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;

  three_sipp_em_core #(.RESET_PC(BASE)) u_core (
    .clk(clk), .rst(rst),
    .imem_addr(imem_addr), .imem_rdata(imem_rdata),
    .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_we(dmem_we),
    .dmem_be(dmem_be), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval)
  );

  // ---- unified RAM: BASE is 64 KB-aligned, so the low bits index it --------
  wire [AW-1:0] iidx   = imem_addr[AW+1:2];
  wire [AW-1:0] didx   = dmem_addr[AW+1:2];
  wire          in_ram = (dmem_addr[31:16] == BASE[31:16]);

  assign imem_rdata = ram[iidx];
  assign dmem_rdata = in_ram ? ram[didx] : 32'h0;

  wire [31:0] cur = ram[didx];
  wire [31:0] merged = {
    dmem_be[3] ? dmem_wdata[31:24] : cur[31:24],
    dmem_be[2] ? dmem_wdata[23:16] : cur[23:16],
    dmem_be[1] ? dmem_wdata[15:8]  : cur[15:8],
    dmem_be[0] ? dmem_wdata[7:0]   : cur[7:0]
  };

  logic [31:0] tohost; logic tohost_we;
  always_ff @(posedge clk) begin
    tohost_we <= 1'b0;
    if (!rst && dmem_we) begin
      if (in_ram) ram[didx] <= merged;
      else if (dmem_addr == TOHOST) begin tohost <= dmem_wdata; tohost_we <= 1'b1; end
    end
  end

  string  hexf; integer i;
  integer maxcyc = 200000, do_trace = 0, cycle = 0;
  initial begin
    if (!$value$plusargs("HEX=%s", hexf)) begin
      $display("ISA: FAIL (no +HEX given)"); $finish;
    end
    void'($value$plusargs("MAXCYC=%d", maxcyc));
    void'($value$plusargs("TRACE=%d", do_trace));
    for (i = 0; i < RAM_WORDS; i = i + 1) ram[i] = 32'h0;
    $readmemh(hexf, ram);
    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
  end

  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;
    if (do_trace && rv)
      $display("[T] cyc=%0d pc=%08x instr=%08x rd=%0d val=%08x",
               cycle, rpc, rins, rrd, rval);
    if (tohost_we) begin
      $display("[ISA] tohost = 0x%08x at cycle %0d", tohost, cycle);
      if (tohost == 32'd1)                   $display("ISA: PASS");
      else if ((tohost & 32'd1337) == 32'd1337)
        $display("ISA: FAIL (unexpected trap, tohost=0x%08x)", tohost);
      else $display("ISA: FAIL (testnum %0d)", tohost >> 1);
      $finish;
    end
    if (cycle > maxcyc) begin
      $display("[ISA] no tohost write within %0d cycles (last retire pc=%08x)",
               maxcyc, rpc);
      $display("ISA: TIMEOUT");
      $finish;
    end
  end
endmodule
