// ============================================================================
// three_sipp_em_soc.sv — "3-SIPP-EM" (wisdom / insight): the OR5 AI/ML class core.
//
// This top-level instantiates the DISTINCT three_sipp_em_core (a from-scratch 3-stage
// RV32IM pipeline — it does NOT wrap three_sipp_esr_core) and provides plain memories
// plus a tohost latch. The ML specialty is NOT an MMIO peripheral: the fused
// signed dot-product / MAC instructions (PDOT / PDOTA, custom-0 opcode 0x0B)
// are decoded and executed inside three_sipp_em_core's own execute datapath.
//
// Address map (family-consistent):
//   IMEM @0 · tohost @0x2000_0000 · DRAM @0x8000_0000
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module three_sipp_em_soc
  import three_sipp_esr_pkg::*;
#(
  parameter int unsigned IMEM_WORDS = 8192,
  parameter int unsigned DRAM_WORDS = 8192,
  parameter logic [XLEN-1:0] TOHOST_ADDR = 32'h2000_0000,
  parameter logic [XLEN-1:0] DRAM_BASE   = 32'h8000_0000
)(
  input  logic              clk,
  input  logic              rst,
  output logic [XLEN-1:0]   tohost,
  output logic              tohost_we,
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val
);
  logic [XLEN-1:0] imem [0:IMEM_WORDS-1];
  logic [XLEN-1:0] dram [0:DRAM_WORDS-1];

  logic [XLEN-1:0] imem_addr, imem_rdata;
  logic [XLEN-1:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic            dmem_re, dmem_we;
  logic [3:0]      dmem_be;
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

  // ---- DISTINCT 3-SIPP-EM RV32IM core (own pipeline + dot-product MAC path) ----
  three_sipp_em_core u_core (
    .clk(clk), .rst(rst),
    .imem_addr(core_iaddr), .imem_rdata(imem_rdata),
    .dmem_addr(core_daddr), .dmem_re(core_dre), .dmem_we(core_dwe),
    .dmem_be(core_dbe), .dmem_wdata(core_dwdata), .dmem_rdata(dmem_rdata),
    .retire_valid(retire_valid), .retire_pc(retire_pc),
    .retire_instr(retire_instr), .retire_rd_we(retire_rd_we),
    .retire_rd(retire_rd), .retire_rd_val(retire_rd_val)
  );

  wire [$clog2(IMEM_WORDS)-1:0] imem_idx = imem_addr[$clog2(IMEM_WORDS)+1:2];
  assign imem_rdata = imem[imem_idx];

  // ---- memory decode -------------------------------------------------------
  wire in_dram = (dmem_addr >= DRAM_BASE) && (dmem_addr < DRAM_BASE + DRAM_WORDS*4);
  wire [$clog2(DRAM_WORDS)-1:0] dram_idx =
        dmem_addr[$clog2(DRAM_WORDS)+1:2] - DRAM_BASE[$clog2(DRAM_WORDS)+1:2];
  wire in_imem = (dmem_addr < IMEM_WORDS*4);
  wire [$clog2(IMEM_WORDS)-1:0] imem_didx = dmem_addr[$clog2(IMEM_WORDS)+1:2];

  assign dmem_rdata = in_dram ? dram[dram_idx]
                    : in_imem ? imem[imem_didx] : 32'h0;

  logic            tohost_we_r;
  logic [XLEN-1:0] tohost_r;
  assign tohost    = tohost_r;
  assign tohost_we = tohost_we_r;

  wire [XLEN-1:0] cur_word = dram[dram_idx];
  wire [XLEN-1:0] merged_word = {
    dmem_be[3] ? dmem_wdata[31:24] : cur_word[31:24],
    dmem_be[2] ? dmem_wdata[23:16] : cur_word[23:16],
    dmem_be[1] ? dmem_wdata[15:8]  : cur_word[15:8],
    dmem_be[0] ? dmem_wdata[7:0]   : cur_word[7:0]
  };

  always_ff @(posedge clk) begin
    tohost_we_r <= 1'b0;
    if (rst) begin
      // memories are $readmemh/testbench-initialised
    end else begin
      if (dmem_we) begin
        if (in_dram) begin
          dram[dram_idx] <= merged_word;
        end else if (dmem_addr == TOHOST_ADDR) begin
          tohost_r    <= dmem_wdata;
          tohost_we_r <= 1'b1;
        end
      end
    end
  end
endmodule
