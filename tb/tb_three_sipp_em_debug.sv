// ============================================================================
// tb_three_sipp_em_debug.sv — self-checking RISC-V Debug-Module testbench for the
// 3-stage 3-SIPP-EM core. 3-SIPP-EM exposes a DMI-register-style debug port (not a
// JTAG TAP), so this TB drives dbg_req/dbg_write/dbg_addr/dbg_wdata directly
// and reads back dbg_rdata — same DATA0/DMCONTROL/DMSTATUS/COMMAND register map
// and Access-Register abstract-command encoding as the three_sipp_esr/mist_es DMs.
//
// Sequence (mirrors tb_three_sipp_esr_debug.sv in intent):
//   1. dmactive + haltreq  -> hart halts (dmstatus.allhalted)
//   2. abstract READ  GPR x1 (the running counter) -> nonzero, progressing
//   3. read dpc -> sane (inside the small program)
//   4. abstract WRITE GPR x1 = sentinel, read it back -> matches
//   5. resume -> the program keeps running and STORES x1 to DRAM; because x1
//      was overwritten to the sentinel, the stored value is >= sentinel, which
//      it never could be from the natural small counter. This proves the
//      debug-written register value is actually IN EFFECT after resume.
//
// NEGATIVE CONTROL (+NEG=1): skip the abstract GPR write. Then x1 stays the
// small natural counter, the stored value never reaches the sentinel, and the
// post-resume check MUST fail — proving the check is load-bearing.
//
// Reports: DEBUG: PASS  /  DEBUG: FAIL (...).
// ============================================================================
`timescale 1ns/1ps

module tb_three_sipp_em_debug;
  localparam [31:0] DRAM_BASE = 32'h8000_0000;
  localparam [31:0] SENTINEL  = 32'h0000_7777;   // debug-written x1 value

  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;

  // ---- core <-> memory wires ----
  logic [31:0] imem_addr, imem_rdata;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic        dmem_re, dmem_we;
  logic [3:0]  dmem_be;
  // The core drives the address phase of a synchronous memory (core_*). This model
  // registers it and then reads its arrays combinationally, which is what a block RAM
  // does internally: address in one cycle, data in the next.
  logic [31:0] core_iaddr, core_daddr, core_dwdata;
  logic        core_dre, core_dwe;
  logic [3:0]  core_dbe;
  always_ff @(posedge clk) begin
    imem_addr <= core_iaddr; dmem_addr <= core_daddr; dmem_wdata <= core_dwdata;
    dmem_be   <= core_dbe;   dmem_re   <= core_dre && !rst; dmem_we <= core_dwe && !rst;
  end

  // retire trace (unused here but the port list needs them)
  logic        rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;

  // ---- DMI debug bus ----
  logic        dbg_req, dbg_write;
  logic [6:0]  dbg_addr;
  logic [31:0] dbg_wdata, dbg_rdata;
  logic        dbg_halted;

  three_sipp_em_core dut (
    .clk(clk), .rst(rst),
    .imem_addr(core_iaddr), .imem_rdata(imem_rdata),
    .dmem_addr(core_daddr), .dmem_re(core_dre), .dmem_we(core_dwe),
    .dmem_be(core_dbe), .dmem_wdata(core_dwdata), .dmem_rdata(dmem_rdata),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval),
    .dbg_req(dbg_req), .dbg_write(dbg_write), .dbg_addr(dbg_addr),
    .dbg_wdata(dbg_wdata), .dbg_rdata(dbg_rdata), .dbg_halted(dbg_halted)
  );

  // ---- memories (mirror three_sipp_em_soc: single-cycle imem, DRAM @0x8000_0000) ----
  logic [31:0] imem [0:8191];
  logic [31:0] dram [0:8191];

  assign imem_rdata = imem[imem_addr[14:2]];

  wire in_dram = (dmem_addr >= DRAM_BASE) && (dmem_addr < DRAM_BASE + 8192*4);
  wire [12:0] dram_idx = dmem_addr[14:2] - DRAM_BASE[14:2];
  assign dmem_rdata = in_dram ? dram[dram_idx] : 32'h0;

  wire [31:0] merged = {
    dmem_be[3] ? dmem_wdata[31:24] : dram[dram_idx][31:24],
    dmem_be[2] ? dmem_wdata[23:16] : dram[dram_idx][23:16],
    dmem_be[1] ? dmem_wdata[15:8]  : dram[dram_idx][15:8],
    dmem_be[0] ? dmem_wdata[7:0]   : dram[dram_idx][7:0]
  };
  always_ff @(posedge clk) begin
    if (!rst && dmem_we && in_dram) dram[dram_idx] <= merged;
  end

  // ---- DMI helper tasks ------------------------------------------------------
  localparam [6:0] DATA0=7'h04, DMCONTROL=7'h10, DMSTATUS=7'h11, COMMAND=7'h17;

  task automatic dmi_write(input [6:0] a, input [31:0] d);
    begin
      @(negedge clk);
      dbg_req = 1'b1; dbg_write = 1'b1; dbg_addr = a; dbg_wdata = d;
      @(negedge clk);
      dbg_req = 1'b0; dbg_write = 1'b0; dbg_wdata = 32'd0;
    end
  endtask

  task automatic dmi_read(input [6:0] a, output [31:0] d);
    begin
      @(negedge clk);
      dbg_req = 1'b1; dbg_write = 1'b0; dbg_addr = a; dbg_wdata = 32'd0;
      #1 d = dbg_rdata;              // combinational read, same cycle
      @(negedge clk);
      dbg_req = 1'b0;
    end
  endtask

  // Access-Register abstract command word (aarsize=32, cmdtype=0).
  function [31:0] arcmd(input bit wr, input [15:0] regno);
    arcmd = (wr << 16) | regno;
  endfunction

  integer errors = 0;
  reg [31:0] v, x1_halt, x1_after, mem_after;
  reg        neg;
  integer    i, halted;

  task automatic check(input [255:0] name, input [31:0] got, input [31:0] exp);
    begin
      if (got !== exp) begin
        $display("[DBG] FAIL %0s: got %08x exp %08x", name, got, exp);
        errors = errors + 1;
      end else $display("[DBG] ok   %0s = %08x", name, got);
    end
  endtask

  initial begin
    neg = 0; if ($value$plusargs("NEG=%d", i)) neg = (i != 0);

    // ---- load the tiny counter+store program into IMEM ----
    for (i = 0; i < 8192; i = i + 1) begin imem[i] = 32'h00000013; dram[i] = 32'd0; end
    imem[0] = 32'h800002b7;   // lui  x5, 0x80000        ; x5 = DRAM base
    imem[1] = 32'h00000093;   // addi x1, x0, 0          ; x1 = 0
    imem[2] = 32'h00108093;   // addi x1, x1, 1  (loop)  ; x1++
    imem[3] = 32'h0012a023;   // sw   x1, 0(x5)          ; mem[DRAM]=x1
    imem[4] = 32'hff9ff06f;   // jal  x0, -8             ; -> loop (0x08)

    dbg_req = 0; dbg_write = 0; dbg_addr = 0; dbg_wdata = 0;
    rst = 1'b1; repeat (6) @(posedge clk); rst = 1'b0;

    // let the program run a while so x1 counts up
    repeat (60) @(posedge clk);

    // ---- 1. enable DM + request halt ----
    dmi_write(DMCONTROL, 32'h0000_0001);    // dmactive
    dmi_write(DMCONTROL, 32'h8000_0001);    // haltreq | dmactive
    halted = 0;
    for (i = 0; i < 40; i = i + 1) begin
      dmi_read(DMSTATUS, v);
      if (v[9]) begin halted = 1; i = 40; end
    end
    if (!halted) begin $display("[DBG] FAIL: hart did not halt"); errors = errors + 1; end
    else $display("[DBG] ok   hart halted (dmstatus=%08x, dbg_halted=%0b)", v, dbg_halted);

    // ---- 2. abstract READ x1 (the running counter) ----
    dmi_write(COMMAND, arcmd(1'b0, 16'h1001));   // read GPR x1 (0x1000+1)
    dmi_read(DATA0, x1_halt);
    if (x1_halt == 32'd0) begin $display("[DBG] FAIL: x1 read as 0"); errors = errors + 1; end
    else $display("[DBG] ok   x1 (at halt) = %0d", x1_halt);

    // ---- 3. read dpc, sanity-check it lands inside the program ----
    dmi_write(COMMAND, arcmd(1'b0, 16'h07b1));   // read dpc
    dmi_read(DATA0, v);
    if (v > 32'h14) begin $display("[DBG] FAIL: dpc=%08x outside program", v); errors = errors + 1; end
    else $display("[DBG] ok   dpc = %08x (inside program)", v);

    // ---- 4. abstract WRITE x1 = SENTINEL, read it back ----
    if (!neg) begin
      dmi_write(DATA0, SENTINEL);
      dmi_write(COMMAND, arcmd(1'b1, 16'h1001));  // write GPR x1
      dmi_write(COMMAND, arcmd(1'b0, 16'h1001));  // read back
      dmi_read(DATA0, v);
      check("x1 write/read", v, SENTINEL);
    end else begin
      $display("[DBG] NEG: skipping abstract GPR write (x1 stays natural counter)");
    end

    // ---- 5. resume and confirm the debug-written value is in effect ----
    dmi_write(DMCONTROL, 32'h4000_0001);    // resumereq | dmactive
    for (i = 0; i < 40; i = i + 1) begin
      dmi_read(DMSTATUS, v);
      if (v[11]) i = 40;                    // allrunning
    end
    if (!v[11]) begin $display("[DBG] FAIL: hart did not resume"); errors = errors + 1; end
    else $display("[DBG] ok   hart resumed (dmstatus=%08x)", v);

    // let it run: the loop does x1++ then sw x1,(x5). If the debug write took
    // effect, x1 continues from SENTINEL, so DRAM[0] becomes >= SENTINEL.
    repeat (200) @(posedge clk);
    mem_after = dram[0];
    $display("[DBG] DRAM[0x80000000] after resume = %08x", mem_after);

    // POSITIVE: memory must reflect the sentinel (counter continued from it).
    // NEGATIVE: x1 was the small natural counter; it never reaches SENTINEL.
    if (mem_after >= SENTINEL) begin
      $display("[DBG] ok   post-resume store used debug-written x1 (%08x >= %08x)",
               mem_after, SENTINEL);
    end else begin
      $display("[DBG] FAIL: post-resume store did NOT use debug-written x1 (%08x < %08x)",
               mem_after, SENTINEL);
      errors = errors + 1;
    end

    if (errors == 0) $display("DEBUG: PASS");
    else             $display("DEBUG: FAIL (%0d errors)", errors);
    $finish;
  end

  initial begin #500000; $display("DEBUG: FAIL (timeout)"); $finish; end
endmodule
