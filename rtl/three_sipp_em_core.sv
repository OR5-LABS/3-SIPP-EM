// ============================================================================
// three_sipp_em_core.sv — "3-SIPP-EM": RV32IMAC_Zicsr with int8/int16 dot products and
// a 4x4 int32 matrix accumulator.
//
//   F : three_sipp_fetch (synchronous instruction memory, BTB + gshare + return stack)
//   X : decode, register read, ALU, branch resolve, CSR/trap, data-memory address phase
//   W : load data, multiply sum, products of the dot-product / matrix units
//   B : result register: sums and accumulator, register write
//
// Custom-0 (opcode 0x0B):
//   funct3=0 PDOT    rd = sum of four signed int8 products
//   funct3=1 PDOTA   rd = rd + PDOT(rs1, rs2)
//   funct3=2 PDOT16  rd = sum of two signed int16 products (low 32 bits)
//   funct3=3 PDOT16A rd = rd + PDOT16(rs1, rs2)
//   funct3=4 POPA    ACC[i][j] += rs1.byte[i] * rs2.byte[j]   (rd not written)
//   funct3=5 ACCRD   rd = ACC[rs1[3:0]]   (index i*4+j)
//   funct3=6 ACCCLR  ACC = 0              (rd not written)
//   funct3=7 is an illegal instruction.
// These units sit in W and take their operands from a W bypass, so they never wait for
// a preceding load or multiply, and accumulations chain through rd every cycle.
//
// Machine mode only; no interrupt inputs.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module three_sipp_em_core
  import three_sipp_esr_pkg::*;
#(
  parameter logic [XLEN-1:0] RESET_PC    = 32'h0000_0000,
  parameter bit              BPRED       = 1'b1,
  parameter int unsigned     BHT_BITS    = 8,
  parameter int unsigned     BTB_BITS    = 7,
  // COMPACT=1 selects the small version of every unit below; same instructions, fewer LUTs.
  // Each can also be set alone (see three_sipp_fetch and three_sipp_div).
  parameter bit              COMPACT     = 1'b0,
  parameter int unsigned     BTB_TAG     = COMPACT ? 10 : 0,
  parameter int unsigned     BTB_TGT     = COMPACT ? 16 : 0,
  parameter bit              BTB_VRAM    = COMPACT,
  parameter bit              DIV_ALIGN   = !COMPACT,
  parameter bit              DIV_STEP2   = !COMPACT,
  parameter bit              AMO_SHARE   = COMPACT, // one comparator for AMOMIN/MAX(U)
  parameter bit              DOT_DSP     = COMPACT, // int8 products of PDOT in 4 DSP blocks
  parameter bit              ACC_DSP     = COMPACT  // matrix unit: 16 DSP blocks, each multiply + accumulate
)(
  input  logic              clk,
  input  logic              rst,
  // Memories are read synchronously: address in one cycle, data in the next.
  output logic [XLEN-1:0]   imem_addr,
  input  logic [XLEN-1:0]   imem_rdata,
  output logic [XLEN-1:0]   dmem_addr,
  output logic              dmem_re,
  output logic              dmem_we,
  output logic [3:0]        dmem_be,
  output logic [XLEN-1:0]   dmem_wdata,
  input  logic [XLEN-1:0]   dmem_rdata,
  // retire trace, one event per retired instruction
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val
`ifdef RISCV_DEBUG
  ,
  // DMI-style register port of the in-core debug unit (DATA0, DMCONTROL, DMSTATUS,
  // COMMAND with Access Register only).
  input  logic              dbg_req,       // 1-cycle strobe: a DMI access
  input  logic              dbg_write,
  input  logic [6:0]        dbg_addr,
  input  logic [31:0]       dbg_wdata,
  output logic [31:0]       dbg_rdata,     // valid in the same cycle
  output logic              dbg_halted
`endif
`ifdef RISCV_FORMAL
  ,
  output logic              rvfi_valid,
  output logic [63:0]       rvfi_order,
  output logic [31:0]       rvfi_insn,
  output logic              rvfi_trap,
  output logic              rvfi_halt,
  output logic              rvfi_intr,
  output logic [1:0]        rvfi_mode,
  output logic [1:0]        rvfi_ixl,
  output logic [4:0]        rvfi_rs1_addr,
  output logic [4:0]        rvfi_rs2_addr,
  output logic [XLEN-1:0]   rvfi_rs1_rdata,
  output logic [XLEN-1:0]   rvfi_rs2_rdata,
  output logic [4:0]        rvfi_rd_addr,
  output logic [XLEN-1:0]   rvfi_rd_wdata,
  output logic [XLEN-1:0]   rvfi_pc_rdata,
  output logic [XLEN-1:0]   rvfi_pc_wdata,
  output logic [XLEN-1:0]   rvfi_mem_addr,
  output logic [3:0]        rvfi_mem_rmask,
  output logic [3:0]        rvfi_mem_wmask,
  output logic [XLEN-1:0]   rvfi_mem_rdata,
  output logic [XLEN-1:0]   rvfi_mem_wdata
`endif
);
  localparam logic [6:0] OP_CUSTOM0 = 7'b0001011;
  localparam logic [6:0] OP_AMO     = 7'b0101111;

  // ==========================================================================
  // Pipeline control
  // ==========================================================================
  logic            x_stall;            // X keeps its instruction
  logic            w_busy;             // W needs another cycle
  logic            rdr_q;              // registered redirect: flushes F and X
  logic [XLEN-1:0] rdr_tgt_q;
  logic            dbg_freeze, dbg_mode;

  // ==========================================================================
  // F
  // ==========================================================================
  logic            fx_valid, x_comp, x_ptaken, x_csr_ok;
  logic [XLEN-1:0] f_pc, x_pc, x_instr, x_ptarget;
  logic            ras_go, upd_en, upd_cond, upd_taken, upd_call, upd_ret;
  logic [XLEN-1:0] upd_target, x_seq;

  three_sipp_fetch #(.RESET_PC(RESET_PC), .RVC(1'b1), .BPRED(BPRED),
                     .BHT_BITS(BHT_BITS), .BTB_BITS(BTB_BITS),
                     .BTB_TAG(BTB_TAG), .BTB_TGT(BTB_TGT), .BTB_VRAM(BTB_VRAM)) u_fetch (
    .clk, .rst, .imem_addr, .imem_rdata,
    .hold(x_stall), .freeze(dbg_freeze), .rdr(rdr_q), .rdr_tgt(rdr_tgt_q), .f_pc,
    .x_valid(fx_valid), .x_pc, .x_instr, .x_comp, .x_csr_ok, .x_ptaken, .x_ptarget,
    .ras_go, .upd_en, .upd_cond, .upd_taken, .upd_call, .upd_ret, .upd_target, .upd_seq(x_seq));

  wire x_v = fx_valid && !rdr_q;       // X holds a right-path instruction

  // ==========================================================================
  // X : decode
  // ==========================================================================
  wire [6:0] opcode = x_instr[6:0];
  wire [4:0] rd     = x_instr[11:7];
  wire [2:0] funct3 = x_instr[14:12];
  wire [4:0] rs1    = x_instr[19:15];
  wire [4:0] rs2    = x_instr[24:20];
  wire [6:0] funct7 = x_instr[31:25];

  logic [XLEN-1:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  three_sipp_esr_immgen u_imm (.instr(x_instr), .imm_i, .imm_s, .imm_b, .imm_u, .imm_j);

  logic legal, is_lui, is_auipc, is_jal, is_jalr, is_branch, is_load, is_store;
  logic is_mul, is_div, is_custom, is_fencei, wr_rd;
  logic is_csr, is_ecall, is_mret;
  logic is_ebreak;
  logic is_amo;
  wire  is_lr      = is_amo && (funct7[6:2] == 5'b00010);
  wire  is_sc      = is_amo && (funct7[6:2] == 5'b00011);
  wire  is_amo_rmw = is_amo && !is_lr && !is_sc;
  logic uses1, uses2;                  // operands needed in X
  always_comb begin
    legal = 1'b1; wr_rd = 1'b0; uses1 = 1'b0; uses2 = 1'b0;
    is_lui = 1'b0; is_auipc = 1'b0; is_jal = 1'b0; is_jalr = 1'b0; is_branch = 1'b0;
    is_load = 1'b0; is_store = 1'b0; is_mul = 1'b0; is_div = 1'b0; is_custom = 1'b0;
    is_fencei = 1'b0; is_ebreak = 1'b0;
    is_csr = 1'b0; is_ecall = 1'b0; is_mret = 1'b0;
    is_amo = 1'b0;
    unique case (opcode)
      OP_LUI:   begin is_lui = 1'b1; wr_rd = 1'b1; end
      OP_AUIPC: begin is_auipc = 1'b1; wr_rd = 1'b1; end
      OP_JAL:   begin is_jal = 1'b1; wr_rd = 1'b1; end
      OP_JALR:  begin is_jalr = 1'b1; wr_rd = 1'b1; uses1 = 1'b1; legal = (funct3 == 3'b000); end
      OP_BRANCH: begin
        is_branch = 1'b1; uses1 = 1'b1; uses2 = 1'b1; legal = (funct3[2:1] != 2'b01);
      end
      OP_LOAD: begin
        is_load = 1'b1; wr_rd = 1'b1; uses1 = 1'b1;
        legal = (funct3[1:0] != 2'b11) && (funct3 != 3'b110);
      end
      OP_STORE: begin
        is_store = 1'b1; uses1 = 1'b1; uses2 = 1'b1; legal = !funct3[2] && (funct3 != 3'b011);
      end
      OP_OPIMM: begin
        wr_rd = 1'b1; uses1 = 1'b1;
        if (funct3 == 3'b001) legal = (funct7 == 7'd0);
        if (funct3 == 3'b101) legal = ({funct7[6], funct7[4:0]} == 6'd0);
      end
      OP_OP: begin
        wr_rd = 1'b1; uses1 = 1'b1; uses2 = 1'b1;
        if (funct7 == 7'b0000001) begin is_div = funct3[2]; is_mul = !funct3[2]; end
        else legal = (funct7 == 7'd0) ||
                     (funct7 == 7'b0100000 && (funct3 == 3'b000 || funct3 == 3'b101));
      end
      OP_AMO: begin
        is_amo = 1'b1; wr_rd = 1'b1; uses1 = 1'b1; uses2 = 1'b1;
        unique case (funct7[6:2])
          5'b00010: legal = (rs2 == 5'd0);
          5'b00011, 5'b00001, 5'b00000, 5'b00100, 5'b01100, 5'b01000,
          5'b10000, 5'b10100, 5'b11000, 5'b11100: ;
          default: legal = 1'b0;
        endcase
        if (funct3 != 3'b010) legal = 1'b0;
      end
      OP_CUSTOM0: begin
        is_custom = 1'b1;
        wr_rd = (funct3 != 3'd4) && (funct3 != 3'd6); legal = (funct3 != 3'd7);
      end
      OP_FENCE: begin is_fencei = (funct3 == 3'b001); legal = (funct3[2:1] == 2'b00); end
      OP_SYSTEM: begin
        if (funct3 == 3'b000) begin
          if ({rd, rs1} != 10'd0) legal = 1'b0;           // both fields must be zero
          else unique case (x_instr[31:20])
            12'h000: is_ecall  = 1'b1;
            12'h001: is_ebreak = 1'b1;
            12'h302: is_mret   = 1'b1;
            12'h105: ;                          // WFI completes at once
            default: legal = 1'b0;
          endcase
        end else begin
          is_csr = 1'b1; wr_rd = 1'b1; uses1 = !funct3[2]; legal = (funct3 != 3'b100);
        end
      end
      default: legal = 1'b0;
    endcase
  end
  wire is_acc_op = is_custom && (funct3 == 3'd1 || funct3 == 3'd3);   // rd is also a source

  // ==========================================================================
  // X : registers and forwarding
  // Results reach the register file through the result register B behind W:
  //   computed in X                 : bypassed from W (w_alu) and B (b_val), no delay
  //   loads, multiplies, units in W : bypassed from B, one cycle of use delay
  //   units that finish in B        : read from the register file, two cycles
  // Custom units read their operands in W, where the previous instruction's result is in B
  // (w_late*), so they do not wait for a load or multiply.
  // ==========================================================================
  logic            w_valid, w_we, w_slow;       // w_we implies rd != 0
  logic [4:0]      w_rd;
  logic [XLEN-1:0] w_alu, w_val;
  logic            b_valid, b_we;               // result register behind W
  logic [4:0]      b_rd;
  logic [XLEN-1:0] b_val;                        // result of W
  logic            w_slow2, b_slow;              // the result is only ready at the end of B
  logic [XLEN-1:0] b_res;                        // what B writes to the register file
  logic            rf_we;
  logic [4:0]      rf_wa, rf_ra1;
  logic [XLEN-1:0] rf_wd, rf_rd1, rf_rd2;
  three_sipp_esr_regfile #(.WRITE_FIRST(0)) u_rf (.clk, .ra1(rf_ra1), .ra2(rs2),
    .rd1(rf_rd1), .rd2(rf_rd2), .we(rf_we), .wa(rf_wa), .wd(rf_wd));
  // third read port (old rd of the accumulating instructions): a second copy
  logic [XLEN-1:0] rf_rd3, rf_nc;
  three_sipp_esr_regfile #(.WRITE_FIRST(0)) u_rf3 (.clk, .ra1(rd), .ra2(5'd0),
    .rd1(rf_rd3), .rd2(rf_nc), .we(rf_we), .wa(rf_wa), .wd(rf_wd));

  wire w_wr = w_valid && w_we;
  wire b_wr = b_valid && b_we;
  wire m1   = w_wr && (w_rd == rs1);
  wire m2   = w_wr && (w_rd == rs2);
  wire n1   = b_wr && (b_rd == rs1);
  wire n2   = b_wr && (b_rd == rs2);
  wire [XLEN-1:0] op1 = m1 ? w_alu : n1 ? b_val : rf_rd1;
  wire [XLEN-1:0] op2 = m2 ? w_alu : n2 ? b_val : rf_rd2;
  wire hz_slow = (uses1 && (m1 ? w_slow : (n1 && b_slow))) || (uses2 && (m2 ? w_slow : (n2 && b_slow))) ||
                 (is_custom && w_slow2 && (m1 || m2));

  // ==========================================================================
  // X : execute
  // ==========================================================================
  // opcode[5] tells OP from OP-IMM; for every other instruction alu_y is not used
  wire [XLEN-1:0] alu_b   = opcode[5] ? op2 : imm_i;
  wire            alu_alt = funct7[5] && (opcode[5] || funct3 == 3'b101);
  logic [XLEN-1:0] alu_y;
  three_sipp_alu u_alu (.op(funct3), .alt(alu_alt), .a(op1), .b(alu_b), .y(alu_y));

  // load/store/JALR address: its own adder, outside the ALU result mux
  wire [XLEN-1:0] ls_addr = op1 + (is_amo ? 32'd0 : is_store ? imm_s : imm_i);
  wire [1:0]      ls_off  = ls_addr[1:0];

  logic br_taken;
  wire  cmp_eq  = (op1 == op2);
  wire  cmp_ltu = (op1 < op2);
  wire  cmp_lt  = (op1[31] != op2[31]) ? op1[31] : cmp_ltu;
  always_comb unique case (funct3[2:1])
    2'b00:   br_taken = cmp_eq  ^ funct3[0];
    2'b10:   br_taken = cmp_lt  ^ funct3[0];
    default: br_taken = cmp_ltu ^ funct3[0];
  endcase

  assign x_seq = x_pc + (x_comp ? 32'd2 : 32'd4);
  wire [XLEN-1:0] x_pcrel  = x_pc + (is_auipc ? imm_u : is_jal ? imm_j : imm_b);
  wire [XLEN-1:0] x_jalr   = {ls_addr[XLEN-1:1], 1'b0};
  wire            is_cti   = legal && (is_branch || is_jal || is_jalr);
  wire            x_taken  = legal && (is_jal || is_jalr || (is_branch && br_taken));
  wire [XLEN-1:0] x_target = is_jalr ? x_jalr : x_pcrel;
  // Every prediction is checked, also on instructions that are not control transfers
  // (a stale entry after code was modified). The two targets are compared separately so
  // that the PC-relative one does not wait for the register operands.
  wire            tgt_ok   = is_jalr ? (x_ptarget == x_jalr) : (x_ptarget == x_pcrel);
  wire            x_mispred = x_taken ? !(x_ptaken && tgt_ok) : x_ptaken;

  // ---- divider --------------------------------------------------------------
  logic            div_start, div_busy, div_done;
  logic [XLEN-1:0] div_result;
  three_sipp_div #(.ALIGN(DIV_ALIGN), .STEP2(DIV_STEP2)) u_div (.clk, .rst, .start(div_start), .is_signed(!funct3[0]), .is_rem(funct3[1]),
    .a(op1), .b(op2), .busy(div_busy), .done(div_done), .result(div_result));
  wire x_div = x_v && is_div;
  logic div_run;                       // the divide in X has been started
  assign div_start = x_div && !div_run && !hz_slow && !w_busy;
  always_ff @(posedge clk) begin
    if (rst || div_done) div_run <= 1'b0;
    else if (div_start)  div_run <= 1'b1;
  end
  // A CSR instruction stays in X for three cycles: older instructions reach the counters
  // (one cycle after they leave X), the CSR is read into a register, the write happens.
  logic [1:0] csr_st;
  wire  csr_wait = x_v && is_csr && (csr_st != 2'd2);
  wire  x_hold   = w_busy || (x_v && hz_slow) || (x_div && !div_done);
  assign x_stall = x_hold || csr_wait;
  always_ff @(posedge clk) begin
    if (rst || !csr_wait) csr_st <= 2'd0;
    else if (!x_hold)     csr_st <= csr_st + 2'd1;
  end

  wire x_go = x_v && !x_stall;         // the instruction in X leaves it this cycle

  // ==========================================================================
  // X : CSRs and traps (shared machine-mode CSR file)
  // ==========================================================================
  wire             x_ebrk_dbg;         // EBREAK entering debug mode: does not retire
  wire  [11:0]     csr_num = x_instr[31:20];
  wire             csr_wen = is_csr && ((funct3[1:0] == 2'b01) || (rs1 != 5'd0));
  wire  [XLEN-1:0] csr_src = funct3[2] ? {27'd0, rs1} : op1;
  logic [XLEN-1:0] csr_rdata, csr_rnow, csr_wdata;
  always_ff @(posedge clk) csr_rdata <= csr_rnow;
  always_comb begin
    unique case (funct3[1:0])
      2'b01:   csr_wdata = csr_src;
      2'b10:   csr_wdata = csr_rdata |  csr_src;
      default: csr_wdata = csr_rdata & ~csr_src;
    endcase
  end
  wire csr_bad   = is_csr && (!x_csr_ok || (csr_wen && csr_num[11:10] == 2'b11));
  wire exc_ill   = !legal || csr_bad;
  wire amo_mis   = is_amo && legal && (op1[1:0] != 2'b00);   // atomics must be aligned
  wire x_exc     = (exc_ill || is_ebreak || is_ecall || amo_mis) && !x_ebrk_dbg;
  wire [3:0]      exc_cause = exc_ill ? CAUSE_ILLEGAL : is_ecall ? CAUSE_ECALL_M :
                              amo_mis ? (is_lr ? 4'd4 : 4'd6) : CAUSE_BREAKPOINT;
  wire [XLEN-1:0] exc_tval  = exc_ill ? x_instr : is_ecall ? 32'd0 : amo_mis ? op1 : x_pc;   // illegal 16-bit code: the code itself
  wire x_kill    = x_exc || x_ebrk_dbg;
  wire x_commit  = x_go && !x_kill;
  // Trap state and counters are updated one cycle after the instruction left X. Nothing
  // can observe it: a trap flushes two slots, and CSR instructions wait (csr_st).
  logic            q_trap, q_mret, q_retire;
  logic [3:0]      q_cause, q_ev;
  logic [XLEN-1:0] q_pc, q_tval;
  always_ff @(posedge clk) begin
    q_trap   <= x_go && x_exc && !rst;
    q_mret   <= x_commit && is_mret && !rst;
    // writing minstret suppresses the increment of the writing instruction itself
    q_retire <= x_commit && !(csr_wen && (csr_num == CSR_MINSTRET || csr_num == CSR_MINSTRETH)) && !rst;
    q_ev     <= {4{x_commit && !rst}} & {is_store, is_load, is_branch && br_taken, is_branch};
    q_cause  <= exc_cause; q_pc <= x_pc; q_tval <= exc_tval;
  end
  logic [XLEN-1:0] mtvec_val, mret_target;
  three_sipp_esr_csr #(
    .MISA_VAL((32'b01 << 30) | (1 << 0) /*A*/ | (1 << 2) /*C*/ | (1 << 8) /*I*/ |
              (1 << 12) /*M*/ | (1 << 23) /*X*/),
    .MIE_MASK(32'h0)                   // no interrupt inputs
  ) u_csr (
    .clk, .rst, .csr_addr(csr_num), .csr_rdata(csr_rnow),
    .csr_we(x_commit && csr_wen), .csr_wdata,
    .priv_o(), .fetch_m_o(), .data_m_o(), .mmwp_o(), .pmpcfg_o(), .pmpaddr_o(),
    .trap_set(q_trap), .trap_cause(q_cause), .trap_interrupt(1'b0),
    .trap_epc(q_pc), .trap_tval(q_tval), .mret(q_mret),
    .retire(q_retire),
    .ev_branch(q_ev[0]), .ev_brtaken(q_ev[1]), .ev_load(q_ev[2]), .ev_store(q_ev[3]),
    .irq_timer(1'b0), .irq_soft(1'b0), .irq_ext(1'b0),
    .mtvec_o(mtvec_val), .mepc_o(mret_target), .irq_req(), .irq_cause());
  wire [XLEN-1:0] trap_target = {mtvec_val[XLEN-1:2], 2'b00};

  // ==========================================================================
  // X : redirect, applied from a register one cycle later
  // ==========================================================================
  wire rdr_d = x_go && (x_kill || is_mret || is_fencei || x_mispred);
  logic            dbg_resume;
  logic [XLEN-1:0] dpc;
  always_ff @(posedge clk) begin
    if (rst) rdr_q <= 1'b0;
    else     rdr_q <= rdr_d || dbg_resume;
    rdr_tgt_q <= dbg_resume ? dpc :
                 x_ebrk_dbg ? x_pc :
                 x_kill     ? trap_target :
                 is_mret    ? mret_target :
                 x_taken    ? x_target : x_seq;
  end

  wire x_link  = (rd == 5'd1) || (rd == 5'd5);
  wire x_rlink = (rs1 == 5'd1) || (rs1 == 5'd5);
  assign ras_go     = x_go && is_cti;
  assign upd_en     = x_commit && is_cti;
  assign upd_cond   = is_branch;
  assign upd_taken  = x_taken;
  assign upd_call   = !is_branch && x_link;
  assign upd_ret    = is_jalr && x_rlink && !x_link;
  assign upd_target = x_target;

  // ==========================================================================
  // X : result, multiplier partial products
  // ==========================================================================
  logic [XLEN-1:0] x_res;
  logic            resv_valid;         // LR/SC reservation (single hart)
  logic [XLEN-1:2] resv_addr;
  wire             sc_ok = resv_valid && (resv_addr == op1[XLEN-1:2]);
  // the ALU result passes one level of selection only
  logic [XLEN-1:0] x_early;
  always_comb begin
    if      (is_lui)            x_early = imm_u;
    else if (is_auipc)          x_early = x_pcrel;
    else if (is_csr)            x_early = csr_rdata;
    else if (is_div)            x_early = div_result;
    else                        x_early = x_seq;               // JAL, JALR
  end
  wire x_is_alu = (opcode[6:0] == OP_OPIMM) || (opcode[6:0] == OP_OP && !is_div);
  wire x_is_ls  = is_load || is_store || is_amo;                                 // W needs the address
  assign x_res = ({XLEN{x_is_alu}} & alu_y) | ({XLEN{x_is_ls}} & ls_addr) |
                 ({XLEN{!x_is_alu && !x_is_ls}} & x_early);

  wire mul_lowop = 1'b0;
  wire               mul_sa = !mul_lowop && (funct3[1:0] == 2'b01 || funct3[1:0] == 2'b10);
  wire               mul_sb = !mul_lowop && (funct3[1:0] == 2'b01);
  wire signed [16:0] mul_ah = {mul_sa & op1[31], op1[31:16]};
  wire signed [16:0] mul_bh = {mul_sb & op2[31], op2[31:16]};
  wire signed [16:0] mul_al = {1'b0, op1[15:0]};
  wire signed [16:0] mul_bl = {1'b0, op2[15:0]};
  (* use_dsp = "yes" *) logic signed [33:0] mul_ll, mul_lh, mul_hl, mul_hh;
  always_ff @(posedge clk) if (!w_busy) begin
    mul_ll <= mul_al * mul_bl; mul_lh <= mul_al * mul_bh;
    mul_hl <= mul_ah * mul_bl; mul_hh <= mul_ah * mul_bh;
  end
  wire signed [34:0] mul_mid = mul_lh + mul_hl;
  wire        [63:0] mul_p   = {mul_hh[31:0], mul_ll[31:0]} + {{13{mul_mid[34]}}, mul_mid, 16'b0};

  // ==========================================================================
  // X/W register
  // ==========================================================================
  logic [XLEN-1:0] w_pc, w_instr, w_opa, w_opb;
  logic            w_late1, w_late2;
  logic            w_load, w_mul, w_custom, w_mul_hi, w_unsigned;
  logic [1:0]      w_width;
  logic [2:0]      w_f3;
  logic            w_late3;
  logic [XLEN-1:0] w_opc;
  logic            w_store, w_amo, w_lr, w_sc, w_sc_ok, w_rmw;
  logic [4:0]      w_amo_f5;
  logic            w_trap;
  wire x_slow = is_load || is_mul ||
                is_custom || is_amo;

  always_ff @(posedge clk) begin
    if (rst) begin
      w_valid <= 1'b0; w_we <= 1'b0; w_slow <= 1'b0;
      w_trap <= 1'b0;
    end else if (!w_busy) begin
      w_valid    <= x_commit || (x_go && x_exc);     // a trapping instruction is reported
      w_trap     <= x_exc;
      w_we       <= wr_rd && legal && (rd != 5'd0) && !x_kill;
      w_slow     <= x_slow;
      w_rd       <= rd;
      w_pc       <= x_pc;
      w_instr    <= x_instr;
      w_alu      <= x_res;
      w_opa      <= m1 ? w_alu : n1 ? b_res : rf_rd1;
      w_opb      <= m2 ? w_alu : n2 ? b_res : rf_rd2;
      w_late1    <= m1;
      w_late2    <= m2;
      w_f3       <= funct3;
      w_width    <= funct3[1:0];
      w_unsigned <= funct3[2];
      w_load     <= is_load;
      w_mul      <= is_mul;
      w_mul_hi   <= (funct3[1:0] != 2'b00);
      w_custom   <= is_custom && legal;
      w_late3    <= w_wr && (w_rd == rd);
      w_opc      <= (b_wr && (b_rd == rd)) ? b_res : rf_rd3;
      w_slow2    <= is_custom;
      w_store    <= is_store && legal && !x_kill;
      w_amo      <= is_amo && legal && !x_kill;
      w_lr       <= is_lr;
      w_sc       <= is_sc;
      w_sc_ok    <= sc_ok;
      w_rmw      <= is_amo_rmw && legal && !x_kill;
      w_amo_f5   <= funct7[6:2];
    end
  end

  // Operands of units in W. The previous instruction's result, if it is one, is in B.
  wire [XLEN-1:0] wa = w_late1 ? b_val : w_opa;
  wire [XLEN-1:0] wb = w_late2 ? b_val : w_opb;

  // ==========================================================================
  // Data memory: X drives the address phase
  // ==========================================================================
  // W takes the bus over for further beats, with X held:
  //   crossing a word : beat 0 keeps word 0 and requests word 1, beat 1 completes
  //   AMO<op>         : beat 0 keeps the old word, beat 1 writes, beat 2 completes
  logic [1:0]      mbeat;
  logic [XLEN-1:0] w0_q;               // first word
  wire             w_cross = w_valid && (w_load || w_store) &&
                             ((w_width == 2'd2 && w_alu[1:0] != 2'b00) || (w_width == 2'd1 && w_alu[1:0] == 2'b11));
  wire             w_xb0   = w_cross && (mbeat == 2'd0);
  wire             w_rmwv  = w_valid && w_rmw;
  assign w_busy = w_xb0 || (w_rmwv && mbeat != 2'd2);
  always_ff @(posedge clk) begin
    if (rst) mbeat <= 2'd0;
    else     mbeat <= w_busy ? mbeat + 2'd1 : 2'd0;
    if (mbeat == 2'd0) w0_q <= dmem_rdata;
  end

  logic [XLEN-1:0] amo_res;
  // AMO_SHARE: w0 < rs2, signed unless funct5[3]; MAX (funct5[2]) takes the other one
  wire amo_lt   = {w0_q[31] ^ !w_amo_f5[3], w0_q[30:0]} < {w_opb[31] ^ !w_amo_f5[3], w_opb[30:0]};
  always_comb if (AMO_SHARE && w_amo_f5[4]) amo_res = (amo_lt ^ w_amo_f5[2]) ? w0_q : w_opb;
  else unique case (w_amo_f5)
    5'b00000: amo_res = w0_q + w_opb;
    5'b00100: amo_res = w0_q ^ w_opb;
    5'b01100: amo_res = w0_q & w_opb;
    5'b01000: amo_res = w0_q | w_opb;
    5'b10000: amo_res = ($signed(w0_q) < $signed(w_opb)) ? w0_q : w_opb;
    5'b10100: amo_res = ($signed(w0_q) > $signed(w_opb)) ? w0_q : w_opb;
    5'b11000: amo_res = (w0_q < w_opb) ? w0_q : w_opb;
    5'b11100: amo_res = (w0_q > w_opb) ? w0_q : w_opb;
    default:  amo_res = w_opb;                                   // SWAP
  endcase

  wire x_mem_go = x_go && legal && !amo_mis;      // the only traps a memory access can take
  wire [3:0]  x_mask = is_amo ? 4'b1111 : (funct3[1:0] == 2'd0) ? 4'b0001 :
                       (funct3[1:0] == 2'd1) ? 4'b0011 : 4'b1111;
  wire [3:0]  w_mask = (w_width == 2'd1) ? 4'b0011 : 4'b1111;      // only halves and words cross
  wire [7:0]  w_be8  = {4'b0, w_mask} << w_alu[1:0];
  wire [63:0] w_st8  = {32'd0, w_opb} << {w_alu[1:0], 3'b000};
  wire [1:0]  x_off  = is_amo ? 2'b00 : ls_off;

  assign dmem_addr  = w_busy ? {w_alu[XLEN-1:2] + (w_rmw ? 30'd0 : 30'd1), 2'b00} : {ls_addr[XLEN-1:2], 2'b00};
  assign dmem_re    = w_busy ? (w_xb0 && w_load) : (x_mem_go && (is_load || is_lr || is_amo_rmw));
  assign dmem_we    = w_busy ? ((w_xb0 && w_store) || (w_rmw && mbeat == 2'd1))
                             : (x_mem_go && (is_store || (is_sc && sc_ok)));
  assign dmem_be    = w_busy ? (w_rmw ? 4'b1111 : w_be8[7:4]) : (x_mask << x_off);
  assign dmem_wdata = w_busy ? (w_rmw ? amo_res : w_st8[63:32]) : (op2 << {x_off, 3'b000});

  // Any store, SC or AMO clears the reservation.
  always_ff @(posedge clk) begin
    if (rst) resv_valid <= 1'b0;
    else if (x_mem_go && (is_store || is_amo)) resv_valid <= is_lr;
    if (x_mem_go && is_lr) resv_addr <= op1[XLEN-1:2];
  end

  wire [63:0] ld_64 = (mbeat[0] ? {dmem_rdata, w0_q} : {32'd0, dmem_rdata}) >> {w_alu[1:0], 3'b000};
  wire [31:0] ld_sh = ld_64[31:0];
  wire [XLEN-1:0] ld_val = (w_width == 2'd0) ? {{24{!w_unsigned & ld_sh[7]}},  ld_sh[7:0]} :
                           (w_width == 2'd1) ? {{16{!w_unsigned & ld_sh[15]}}, ld_sh[15:0]} : ld_sh;

  // ==========================================================================
  // W : custom units
  // ==========================================================================
  logic signed [15:0] p8 [0:3];
  // W forms the products, B adds them up. The accumulating forms add rd in B; a value
  // written by the instruction just before comes from b_last, so they chain every cycle.
  logic               b_unit, b_late3;
  logic [2:0]         b_f3;
  logic [3:0]         b_ix;
  logic [XLEN-1:0]    b_opc, b_last;
  logic signed [15:0] b_op [0:3][0:3];             // outer product, rs1 byte i * rs2 byte j
  logic signed [16:0] s01, s23;                    // int8 products, added in pairs
  (* use_dsp = "yes" *) logic signed [31:0] q0, q1;   // int16 products
  wire                dot16 = w_f3[1];
  wire signed [15:0]  p8d [0:3];                   // DOT_DSP: the same products in DSP blocks
  generate if (DOT_DSP) begin : g_dot
    for (genvar gi = 0; gi < 4; gi++) begin : r
      (* use_dsp = "yes" *) wire signed [15:0] m = $signed(wa[8*gi +: 8]) * $signed(wb[8*gi +: 8]);
      assign p8d[gi] = m;
    end
  end endgenerate
  always_comb for (int i = 0; i < 4; i++)
    p8[i] = DOT_DSP ? p8d[i] : $signed(wa[8*i +: 8]) * $signed(wb[8*i +: 8]);
  always_ff @(posedge clk) begin
    b_slow <= w_slow2 && !rst;
    b_unit <= w_done && w_custom && !w_trap && !rst;
    b_f3   <= w_f3; b_ix <= wa[3:0]; b_late3 <= w_late3 && w_f3[0]; b_opc <= w_f3[0] ? w_opc : '0; b_last <= b_res;
    if (!dot16) begin
      q0 <= '0; q1 <= '0;
    end else begin
      q0 <= $signed(wa[15:0])  * $signed(wb[15:0]);
      q1 <= $signed(wa[31:16]) * $signed(wb[31:16]);
    end
    // each pair is zero unless its instruction type is present, so B needs no selection
    s01    <= dot16 ? '0 : 17'(p8[0]) + 17'(p8[1]);
    s23    <= dot16 ? '0 : 17'(p8[2]) + 17'(p8[3]);
    for (int i = 0; i < 4; i++)
      for (int j = 0; j < 4; j++) b_op[i][j] <= $signed(wa[8*i +: 8]) * $signed(wb[8*j +: 8]);
  end
  // 4x4 int32 accumulator, updated and read in B so that POPA and ACCRD stay in order
  logic [XLEN-1:0] acc [0:15];
  integer ai;
  initial for (ai = 0; ai < 16; ai = ai + 1) acc[ai] = '0;
  // ACC_DSP: the same registers inside DSP blocks (product register, then accumulator)
  wire [XLEN-1:0] acc_dq [0:15];
  generate if (ACC_DSP) begin : g_acc
    wire acc_clr = b_unit && (b_f3 == 3'd6), acc_en = b_unit && (b_f3 == 3'd4);
    for (genvar gi = 0; gi < 4; gi++) begin : r
      for (genvar gj = 0; gj < 4; gj++) begin : c
        logic signed [15:0] m = '0;
        (* use_dsp = "yes" *) logic signed [31:0] p = '0;
        always_ff @(posedge clk) begin
          m <= $signed(wa[8*gi +: 8]) * $signed(wb[8*gj +: 8]);
          if (acc_clr)     p <= '0;
          else if (acc_en) p <= p + 32'(m);
        end
        assign acc_dq[4*gi+gj] = p;
      end
    end
  end endgenerate
  always_ff @(posedge clk) if (b_unit && !ACC_DSP) begin
    for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++)
      if (b_f3 == 3'd4)      acc[4*i+j] <= acc[4*i+j] + 32'(b_op[i][j]);
      else if (b_f3 == 3'd6) acc[4*i+j] <= '0;
  end
  wire [XLEN-1:0] b_dot = (q0 | 32'(s01)) + (q1 | 32'(s23)) + (b_late3 ? b_last : b_opc);
  assign b_res  = !b_slow ? b_val : b_f3[2] ? (ACC_DSP ? acc_dq[b_ix] : acc[b_ix]) : b_dot;

  // ==========================================================================
  // W : writeback and retirement
  // ==========================================================================
  always_comb begin
    if      (w_load)   w_val = ld_val;
    else if (w_mul)    w_val = w_mul_hi ? mul_p[63:32] : mul_p[31:0];
    else if (w_amo)    w_val = w_lr ? dmem_rdata : w_sc ? {31'd0, !w_sc_ok} : w0_q;
    else               w_val = w_alu;
  end
  wire w_done = w_valid && !w_busy;

  logic [XLEN-1:0] b_pc, b_instr;
  always_ff @(posedge clk) begin
    if (rst) begin
      b_valid <= 1'b0; b_we <= 1'b0;
    end else begin
      b_valid <= w_done;
      b_we    <= w_we;
    end
    b_rd <= w_rd; b_val <= w_val; b_pc <= w_pc; b_instr <= w_instr;
  end

  logic            dbg_gpr_we;
  logic [4:0]      dbg_gpr_no;
  logic [XLEN-1:0] dbg_gpr_wd;
  assign rf_ra1 = dbg_mode ? dbg_gpr_no : rs1;
  assign rf_we  = dbg_gpr_we || b_wr;
  assign rf_wa  = dbg_gpr_we ? dbg_gpr_no : b_rd;
  assign rf_wd  = dbg_gpr_we ? dbg_gpr_wd : b_res;
  assign retire_valid  = b_valid;
  assign retire_pc     = b_pc;
  assign retire_instr  = b_instr;
  assign retire_rd_we  = b_wr;
  assign retire_rd     = b_rd;
  assign retire_rd_val = b_res;

`ifdef RISCV_DEBUG
  // ==========================================================================
  // Debug. A halt request (or an EBREAK) stops instruction issue; everything already
  // issued completes; then the core parks with dpc = the next instruction. No
  // instruction is dropped or executed twice.
  // ==========================================================================
  logic       halt_want, ebrk_pend;
  logic [2:0] dcsr_cause;              // 1 = EBREAK, 3 = halt request
  assign dbg_halted = dbg_mode;
  assign dbg_freeze = dbg_mode || halt_want || ebrk_pend;
  wire   dbg_enter  = !dbg_mode && (halt_want || ebrk_pend) && !fx_valid && !w_valid && !b_valid && !rdr_q;
  // DMI registers. COMMAND: Access Register, bit 16 = write, bits 15:0 = register number
  // (0x1000+n = GPR n, 0x7b1 = dpc, 0x7b0 = dcsr), executed at once while halted.
  localparam logic [6:0] DM_DATA0 = 7'h04, DM_DMCONTROL = 7'h10, DM_DMSTATUS = 7'h11, DM_COMMAND = 7'h17;
  logic            dbg_active, dbg_haltreq, gpr_we_q;
  logic [4:0]      gpr_no_q;
  logic [31:0]     dm_data0;
  wire             dmi_wr  = dbg_req && dbg_write;
  wire             cmd_go  = dmi_wr && (dbg_addr == DM_COMMAND) && dbg_mode;
  wire             cmd_gpr = (dbg_wdata[15:5] == 11'h080);
  assign halt_want  = dbg_active && dbg_haltreq;
  assign x_ebrk_dbg = is_ebreak && dbg_active;
  assign dbg_resume = dbg_mode && dmi_wr && (dbg_addr == DM_DMCONTROL) && dbg_wdata[30];
  assign dbg_gpr_we = gpr_we_q;
  assign dbg_gpr_no = gpr_we_q ? gpr_no_q : dbg_wdata[4:0];
  assign dbg_gpr_wd = dm_data0;
  always_comb unique case (dbg_addr)
    DM_DATA0    : dbg_rdata = dm_data0;
    DM_DMCONTROL: dbg_rdata = {dbg_haltreq, 30'd0, dbg_active};
    // {allrunning, anyrunning, allhalted, anyhalted} = bits 11..8
    DM_DMSTATUS : dbg_rdata = {20'd0, {2{!dbg_mode}}, {2{dbg_mode}}, 8'd0};
    default     : dbg_rdata = 32'd0;
  endcase
  always_ff @(posedge clk) begin
    if (rst) begin
      dbg_mode <= 1'b0; ebrk_pend <= 1'b0; dpc <= '0; dcsr_cause <= 3'd0;
      dbg_active <= 1'b0; dbg_haltreq <= 1'b0; dm_data0 <= '0; gpr_we_q <= 1'b0; gpr_no_q <= '0;
    end else begin
      gpr_we_q <= 1'b0;
      if (x_go && x_ebrk_dbg) ebrk_pend <= 1'b1;
      if (dbg_enter) begin
        dbg_mode <= 1'b1; ebrk_pend <= 1'b0; dpc <= f_pc; dcsr_cause <= ebrk_pend ? 3'd1 : 3'd3;
      end
      if (dbg_resume) dbg_mode <= 1'b0;
      if (dmi_wr && dbg_addr == DM_DATA0) dm_data0 <= dbg_wdata;
      if (dmi_wr && dbg_addr == DM_DMCONTROL) begin
        dbg_active <= dbg_wdata[0]; dbg_haltreq <= dbg_wdata[31];
      end
      if (cmd_go && dbg_wdata[16]) begin
        if (cmd_gpr) begin gpr_we_q <= 1'b1; gpr_no_q <= dbg_wdata[4:0]; end
        else if (dbg_wdata[15:0] == 16'h07b1) dpc <= {dm_data0[31:1], 1'b0};
        else if (dbg_wdata[15:0] == 16'h07b0) dcsr_cause <= dm_data0[8:6];
      end else if (cmd_go) begin
        if (cmd_gpr) dm_data0 <= rf_rd1;
        else if (dbg_wdata[15:0] == 16'h07b1) dm_data0 <= dpc;
        else if (dbg_wdata[15:0] == 16'h07b0) dm_data0 <= {23'd0, dcsr_cause, 6'd0};
      end
    end
  end
`else
  assign dbg_mode = 1'b0; assign dbg_freeze = 1'b0; assign dbg_resume = 1'b0; assign dpc = '0;
  assign x_ebrk_dbg = 1'b0;
  assign dbg_gpr_we = 1'b0; assign dbg_gpr_no = 5'd0; assign dbg_gpr_wd = '0;
`endif

`ifdef RISCV_FORMAL
  // ==========================================================================
  // RVFI: one instruction per retirement, all fields describe the instruction in B.
  // Registers an instruction does not read are reported as x0. Accesses that cross a
  // word report their first word; atomics report no memory access (both are limits of
  // this trace, not of the core).
  // ==========================================================================
  logic [63:0]     order_q;
  logic [4:0]      w_rs1a, w_rs2a;
  logic [XLEN-1:0] w_pcn;
  wire             x_rd1 = (uses1 || is_custom) && legal, x_rd2 = (uses2 || is_custom) && legal && !(opcode == OP_AMO && is_lr);
  always_ff @(posedge clk) begin
    if (rst) order_q <= 64'd0;
    else if (b_valid) order_q <= order_q + 64'd1;
    if (!w_busy) begin
      w_rs1a <= x_rd1 ? rs1 : 5'd0;
      w_rs2a <= x_rd2 ? rs2 : 5'd0;
      w_pcn  <= x_kill ? trap_target : is_mret ? mret_target : x_taken ? x_target : x_seq;
    end
  end
  wire [3:0] w_lane = ((w_width == 2'd0) ? 4'b0001 : (w_width == 2'd1) ? 4'b0011 : 4'b1111) << w_alu[1:0];
  logic [4:0]      b_rs1a, b_rs2a;
  logic [XLEN-1:0] b_rs1v, b_rs2v, b_pcn, b_maddr, b_mrd, b_mwd;
  logic [3:0]      b_rm, b_wm;
  logic            b_trap;
  always_ff @(posedge clk) begin
    b_rs1a <= w_rs1a; b_rs1v <= (w_rs1a == 5'd0) ? '0 : wa;
    b_rs2a <= w_rs2a; b_rs2v <= (w_rs2a == 5'd0) ? '0 : wb;
    b_pcn  <= w_pcn;  b_maddr <= {w_alu[XLEN-1:2], 2'b00};
    b_rm   <= (w_load && !w_trap) ? w_lane : 4'd0;
    b_wm   <= w_store ? w_lane : 4'd0;
    b_mrd  <= (mbeat == 2'd0) ? dmem_rdata : w0_q;
    b_mwd  <= (w_opb & ((w_width == 2'd0) ? 32'h0000_00FF : (w_width == 2'd1) ? 32'h0000_FFFF
                                                          : 32'hFFFF_FFFF)) << {w_alu[1:0], 3'b000};
    b_trap <= w_trap;
  end
  assign rvfi_valid     = b_valid;
  assign rvfi_order     = order_q;
  assign rvfi_insn      = b_instr;
  assign rvfi_trap      = b_trap;
  assign rvfi_halt      = 1'b0;
  assign rvfi_intr      = 1'b0;
  assign rvfi_mode      = 2'b11;
  assign rvfi_ixl       = 2'b01;
  assign rvfi_rs1_addr  = b_rs1a;
  assign rvfi_rs2_addr  = b_rs2a;
  assign rvfi_rs1_rdata = b_rs1v;
  assign rvfi_rs2_rdata = b_rs2v;
  assign rvfi_rd_addr   = b_we ? b_rd  : 5'd0;
  assign rvfi_rd_wdata  = b_we ? b_res : 32'd0;
  assign rvfi_pc_rdata  = b_pc;
  assign rvfi_pc_wdata  = b_pcn;
  assign rvfi_mem_addr  = b_maddr;
  assign rvfi_mem_rmask = b_rm;
  assign rvfi_mem_wmask = b_wm;
  assign rvfi_mem_rdata = b_mrd;
  assign rvfi_mem_wdata = b_mwd;
`endif
endmodule
