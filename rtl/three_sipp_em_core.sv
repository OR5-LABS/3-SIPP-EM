// ============================================================================
// three_sipp_em_core.sv — "3-SIPP-EM" (wisdom / insight): the OR5 AI/ML class core.
//
// DISTINCT microarchitecture (does NOT instantiate three_sipp_esr_core). 3-SIPP-EM is a
// compact 3-stage in-order RV32IM machine written from scratch for this core:
//
//     Stage 1  IF      : PC + instruction fetch (single-cycle IMEM).
//     Stage 2  DE      : decode + register read + EXECUTE (ALU / MAC tree /
//                        branch resolve / AGU) in a single combinational stage.
//     Stage 3  WB      : memory result mux + register writeback.
//
// The single decode/execute stage keeps the datapath short; multi-cycle M-ext
// (mul/div) and the load-use path stall the front end via a simple 2-entry
// hazard interlock rather than a deep forwarding matrix. This is deliberately a
// different shape from three_sipp_esr's 5-stage classic pipeline.
//
// SPECIALTY (idea from SiFive X280 / RVV lane MACs — 100% original RTL): a
// fused signed DOT-PRODUCT instruction executed as a real ALU-path op in the
// EXECUTE stage. rs1/rs2 each pack four signed 8-bit lanes; the datapath forms
// four signed 8x8 products and reduces them in a balanced MAC tree:
//
//     PDOT   rd, rs1, rs2   (custom-0 0x0B, funct3=0):
//         rd = S(a0*b0) + S(a1*b1) + S(a2*b2) + S(a3*b3)
//     PDOTA  rd, rs1, rs2   (custom-0 0x0B, funct3=1):   (multiply-accumulate)
//         rd = rd_old + [ dot product as above ]
//
// where aN/bN are the signed bytes of rs1/rs2. This is the workhorse reduction
// of every matmul / conv / attention kernel, done in one instruction with no
// software MAC loop, in the core's own execute datapath.
//
// WIDENED AI DATAPATH (mixed-precision) — this core now also carries a genuinely
// wider-lane fused dot product for int16 ML kernels (a 16x16 multiplier path,
// distinct from the 8x8 path above):
//
//     PDOT16  rd, rs1, rs2  (custom-0 0x0B, funct3=2):
//         rd = S(h0*g0) + S(h1*g1)          (two signed 16-bit lanes)
//     PDOT16A rd, rs1, rs2  (custom-0 0x0B, funct3=3):   (multiply-accumulate)
//         rd = rd_old + [ int16 dot as above ]
//
// where h0/h1 are the low/high signed halfwords of rs1 and g0/g1 those of rs2.
// Together PDOT/PDOTA (int8, 4 lanes) and PDOT16/PDOT16A (int16, 2 lanes) give
// 3-SIPP-EM a mixed-precision int8+int16 in-pipeline dot-product datapath.
//
// MATRIX-TILE ENGINE (the deepening — from dot-product to a systolic tile MAC):
// 3-SIPP-EM now carries a 4x4 int32 ACCUMULATOR register file (ACC[i][j], i=row,
// j=col) and an outer-product-accumulate instruction. A full 4x4·4x4 int8->int32
// matrix multiply C = A·B is the sum of four rank-1 outer products, one per
// shared K-index k: C += A[:,k] (x) B[k,:]. Each such rank-1 update is done by a
// single POPA instruction, which multiplies a 4-lane int8 column by a 4-lane
// int8 row and accumulates all 16 int32 products into ACC in one shot:
//
//     POPA   rd, rs1, rs2   (custom-0 0x0B, funct3=4):   (outer-product-accum)
//         for i in 0..3, j in 0..3:  ACC[i][j] += sbyte(rs1)_i * sbyte(rs2)_j
//         (rd is not architecturally written; rs1 = column A[:,k], rs2 = row B[k,:])
//     ACCCLR rd, rs1, rs2   (custom-0 0x0B, funct3=6):   (zero the accumulators)
//         for all i,j:  ACC[i][j] = 0        (rd not written)
//     ACCRD  rd, rs1, rs2   (custom-0 0x0B, funct3=5):   (read one accumulator)
//         rd = ACC[ rs1[3:0] ]   (linear index i*4+j into the 16 int32 cells)
//
// So a 4x4 tile multiply is: ACCCLR ; POPA(k=0) ; POPA(k=1) ; POPA(k=2) ;
// POPA(k=3) ; then 16x ACCRD to extract C. This is the exact primitive a
// systolic/tensor tile engine performs, expressed in the core's own datapath
// with no software MAC loop — the deepening from a scalar reduction (PDOT) to a
// genuine matrix-tile MAC with a persistent int32 accumulator file.
//
// MACHINE-MODE Zicsr + TRAPS: SYSTEM is a real decode, not a NOP. CSRRW/S/C
// (and their immediate forms) read and write the shared three_sipp_esr_csr M-mode
// register file from the DE stage; illegal instruction, ECALL and EBREAK vector
// to mtvec with mepc/mcause/mtval set, and MRET returns to mepc. This is what
// lets the official riscv-tests "p" environment run on this core.
//
// Reuses ONLY the shared leaf cells: three_sipp_esr_pkg (types), three_sipp_esr_alu
// (RV32I/ALU math), three_sipp_esr_muldiv (M-ext), three_sipp_esr_immgen (immediates),
// three_sipp_esr_regfile (32x32 GPRs), three_sipp_esr_csr (M-mode CSR file + trap/MRET).
// Everything else here is original to 3-SIPP-EM.
// ============================================================================
`include "three_sipp_esr_pkg.sv"

module three_sipp_em_core
  import three_sipp_esr_pkg::*;
#(
  // Reset vector. three_sipp_em_soc runs from IMEM at 0 (the default); the official
  // riscv-tests harness links its images at 0x8000_0000 and overrides this.
  parameter logic [XLEN-1:0] RESET_PC = 32'h0000_0000
)(
  input  logic              clk,
  input  logic              rst,
  // instruction memory (single-cycle, word addressed)
  output logic [XLEN-1:0]   imem_addr,
  input  logic [XLEN-1:0]   imem_rdata,
  // data memory
  output logic [XLEN-1:0]   dmem_addr,
  output logic              dmem_re,
  output logic              dmem_we,
  output logic [3:0]        dmem_be,
  output logic [XLEN-1:0]   dmem_wdata,
  input  logic [XLEN-1:0]   dmem_rdata,
  // retire trace
  output logic              retire_valid,
  output logic [XLEN-1:0]   retire_pc,
  output logic [XLEN-1:0]   retire_instr,
  output logic              retire_rd_we,
  output logic [4:0]        retire_rd,
  output logic [XLEN-1:0]   retire_rd_val
`ifdef RISCV_DEBUG
  ,
  // ---- RISC-V Debug Module interface (DMI-register style) -------------------
  // Guarded by RISCV_DEBUG so the compliance/SoC build (which connects the core
  // by name without these ports) sees the ORIGINAL port list, byte-for-byte
  // unchanged. A small in-core Debug Module decodes a DMI-style register bus
  // (DATA0/DMCONTROL/DMSTATUS/COMMAND, same abstract-command encoding as the
  // three_sipp_esr/mist_es reference DMs) and implements: haltreq -> halt at the next
  // instruction boundary (dpc/dcsr.cause saved), abstract GPR read+write while
  // halted (via the shadow mirror + the RF write port), and resumereq -> restore
  // dpc->PC and continue. ebreak while debug-enabled also enters debug.
  input  logic              dbg_req,       // 1-cycle strobe: a DMI access
  input  logic              dbg_write,     // 1 = write, 0 = read
  input  logic [6:0]        dbg_addr,      // DMI register address
  input  logic [31:0]       dbg_wdata,     // DMI write data
  output logic [31:0]       dbg_rdata,     // DMI read data (valid same cycle)
  output logic              dbg_halted     // hart is parked in debug mode
`endif
`ifdef RISCV_FORMAL
  ,
  // ---- RVFI retirement port (single channel; driven from the WB stage) ------
  // Guarded by RISCV_FORMAL so the compliance/SoC build (which connects the
  // core by name without these ports) sees the ORIGINAL port list unchanged.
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
  // custom-0 opcode carrying the 3-SIPP-EM dot-product specialty
  localparam logic [6:0] OP_THREE_SIPP_EM = 7'b0001011;   // 0x0B (custom-0)
  // A-extension (atomics) opcode
  localparam logic [6:0] OP_AMO    = 7'b0101111;   // LR/SC/AMO<op>.W

  // ==========================================================================
  // Stage 1 : IF  — program counter + fetch
  // ==========================================================================
  logic [XLEN-1:0] pc, pc_if;
  logic            de_valid;          // is there a live instruction in DE?
  logic [XLEN-1:0] de_pc, de_instr;
  logic            de_is_comp;        // the DE instruction was a 16-bit RVC form
  logic            de_ill_c;          // ... and its 16-bit encoding was illegal

  // WB-stage carries (produced by DE, consumed one cycle later). Because the
  // memories are single-cycle (data returns in the DE cycle), the load result
  // is fully computed and extended in DE and carried here as wb_val — WB is a
  // pure writeback with no memory dependence, so there is no cross-cycle
  // dmem_rdata hazard.
  logic            wb_valid;
  logic [XLEN-1:0] wb_pc, wb_instr;
  logic [4:0]      wb_rd;
  logic            wb_rd_we;
  logic            wb_trap;           // the WB instruction took a trap
  logic [XLEN-1:0] wb_val;            // final value to write back (any source)

  // minstret strobe: a trapping instruction is not a retired instruction.
  wire             instret_ev = wb_valid && !wb_trap;

`ifdef RISCV_FORMAL
  // ---- RVFI metadata carried WB alongside the committing instruction --------
  // Sampled from the DE stage (which is where three_sipp_em executes + accesses memory,
  // since the memories are single-cycle) and presented one cycle later at WB,
  // so the RVFI port reflects the actually-retired instruction.
  logic [XLEN-1:0] wb_pc_wdata;                 // architectural next PC
  logic [4:0]      wb_rvfi_rs1, wb_rvfi_rs2;
  logic [XLEN-1:0] wb_rvfi_rs1v, wb_rvfi_rs2v;
  logic [XLEN-1:0] wb_rvfi_maddr;               // aligned mem address
  logic [3:0]      wb_rvfi_rmask, wb_rvfi_wmask;
  logic [XLEN-1:0] wb_rvfi_mrdata, wb_rvfi_mwdata;
  logic [63:0]     rvfi_order_r;
`endif

  // control transfer request out of DE
  logic            de_redirect;
  logic [XLEN-1:0] de_target;

  // multi-cycle M-extension interlock
  logic            md_start;
  logic            md_busy, md_done;
  logic [XLEN-1:0] md_result;
  md_op_e          md_op;
  logic            md_inflight;       // an MD op has been launched, awaiting done
  logic [4:0]      md_rd;
  logic [XLEN-1:0] md_pc, md_instr;
`ifdef RISCV_FORMAL
  logic [4:0]      md_rvfi_rs1, md_rvfi_rs2;
  logic [XLEN-1:0] md_rvfi_rs1v, md_rvfi_rs2v, md_pc_next;
`endif

  // Load-use hazard: a load in WB feeding the instruction now in DE must stall.
  logic            load_use_stall;

  // Overall front-end stall: DE cannot advance this cycle.
  logic            de_stall;
`ifdef FORMAL_SLANG
  logic            de_stall_nonmem;   // declared early: yosys-slang rejects use-before-declaration
`endif

  // ==========================================================================
  // IF : RV32C fetch — 16-bit decompression + word-straddle fetch buffer.
  // The instruction memory is single-cycle (imem_rdata is the word at imem_addr).
  // A compressed instruction is the halfword at PC (pc[1] picks hi/lo). A 32-bit
  // instruction whose low half sits at pc[1]==1 STRADDLES two words: beat 1
  // captures the low half (imem_rdata[31:16]) and re-fetches the next word; beat 2
  // combines {next_word[15:0], captured_low}. The straddle beat produces no
  // instruction (a fetch bubble), so DE holds a NOP for that one cycle.
  // ==========================================================================
  logic        straddle;          // in the 2nd (combine) beat of a straddling 32b
  logic [15:0] strad_lo;          // low half captured on beat 1

  // straddle beat re-reads the next aligned word; otherwise fetch the word at PC.
  assign imem_addr = straddle ? ({pc[XLEN-1:2], 2'b00} + 32'd4) : pc;

  // decompress the halfword selected by pc[1]
  wire [15:0] fetch_half = pc[1] ? imem_rdata[31:16] : imem_rdata[15:0];
  wire [31:0] c_instr32;
  wire        c_is_comp, c_illegal;
  three_sipp_esr_rvc u_rvc (.instr16(fetch_half), .instr32(c_instr32),
                     .is_compressed(c_is_comp), .decomp_illegal(c_illegal));

  // a 32-bit instruction whose low half is at pc[1]==1 needs a 2nd fetch beat
  wire        need_straddle = !c_is_comp && pc[1] && !straddle;
  // the instruction word presented to DE this cycle
  wire [31:0] fetched_instr = straddle  ? {imem_rdata[15:0], strad_lo}
                            : c_is_comp ? (c_illegal ? 32'h0000_0013 : c_instr32)
                            : imem_rdata;
  // PC increment: 2 for a compressed instr, 4 otherwise.
  wire [XLEN-1:0] fetch_incr = c_is_comp ? 32'd2 : 32'd4;

  // ---- fetch prediction (FETCH_PREDICT=0 to disable) -------------------------
  // JAL is followed from fetch; returns (jalr x0, 0(x1|x5)) come from a 4-entry
  // stack and are verified in execute. The stack updates only for instructions
  // handed to execute, so flushed fetches never touch it.
  localparam bit FETCH_PREDICT = 1'b1;
  logic [XLEN-1:0] ras [0:3];
  logic [1:0]      ras_sp;
  logic            x_pred;                       // execute instr already steered fetch
  logic [XLEN-1:0] x_pred_target;
  wire             f_jal  = fetched_instr[6:0] == 7'b1101111;
  wire             f_call = (f_jal || fetched_instr[6:0] == 7'b1100111) &&
                            (fetched_instr[11:7] == 5'd1 || fetched_instr[11:7] == 5'd5);
  wire             f_ret  = fetched_instr[6:0] == 7'b1100111 && fetched_instr[14:12] == 3'b000 &&
                            fetched_instr[11:7] == 5'd0 && fetched_instr[31:20] == 12'd0 &&
                            (fetched_instr[19:15] == 5'd1 || fetched_instr[19:15] == 5'd5);
  wire [XLEN-1:0]  f_jal_target = pc + {{12{fetched_instr[31]}}, fetched_instr[19:12],
                                        fetched_instr[20], fetched_instr[30:21], 1'b0};
  wire             f_pred = FETCH_PREDICT && (f_jal || f_ret);
  wire [XLEN-1:0]  f_pred_target = f_jal ? f_jal_target : ras[ras_sp - 2'd1];

  // ==========================================================================
  // Stage 2 : DE  — decode fields
  // ==========================================================================
  wire [6:0] opcode = de_instr[6:0];
  wire [4:0] rd     = de_instr[11:7];
  wire [2:0] funct3 = de_instr[14:12];
  wire [4:0] rs1    = de_instr[19:15];
  wire [4:0] rs2    = de_instr[24:20];
  wire [6:0] funct7 = de_instr[31:25];

  // ---- A-extension (atomics) decode fields ---------------------------------
  // AMO opcode 0101111, funct3=010 (word). funct5 = de_instr[31:27] selects op.
  wire [4:0] amo_f5   = de_instr[31:27];
  wire       is_lr    = (opcode==OP_AMO) && (funct3==3'b010) && (amo_f5==5'b00010);
  wire       is_sc    = (opcode==OP_AMO) && (funct3==3'b010) && (amo_f5==5'b00011);
  // a recognised AMO funct5. LR requires rs2==0. Anything else is illegal.
  wire       amo_valid =
      (amo_f5==5'b00010 && rs2==5'd0) ||                 // LR.W (rs2 must be 0)
      (amo_f5==5'b00011) ||                              // SC.W
      (amo_f5==5'b00001) ||                              // AMOSWAP.W
      (amo_f5==5'b00000) ||                              // AMOADD.W
      (amo_f5==5'b00100) ||                              // AMOXOR.W
      (amo_f5==5'b01100) ||                              // AMOAND.W
      (amo_f5==5'b01000) ||                              // AMOOR.W
      (amo_f5==5'b10000) ||                              // AMOMIN.W
      (amo_f5==5'b10100) ||                              // AMOMAX.W
      (amo_f5==5'b11000) ||                              // AMOMINU.W
      (amo_f5==5'b11100);                                // AMOMAXU.W
  // an AMO<op> read-modify-write (not LR, not SC)
  wire       is_amo_rmw = (opcode==OP_AMO) && (funct3==3'b010) &&
                          amo_valid && !is_lr && !is_sc;

  // immediates (shared leaf cell)
  wire [XLEN-1:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  three_sipp_esr_immgen u_imm (
    .instr(de_instr), .imm_i(imm_i), .imm_s(imm_s),
    .imm_b(imm_b), .imm_u(imm_u), .imm_j(imm_j)
  );

  // register file (shared leaf cell). WRITE_FIRST=1: a value written by WB this
  // cycle is visible to the DE read in the same cycle (covers back-to-back
  // producer->consumer since WB writes as DE reads).
  logic [XLEN-1:0] rf_rd1, rf_rd2;
  logic            rf_we;
  logic [4:0]      rf_wa;
  logic [XLEN-1:0] rf_wd;
  three_sipp_esr_regfile #(.WRITE_FIRST(1)) u_rf (
    .clk(clk), .ra1(rs1), .ra2(rs2), .rd1(rf_rd1), .rd2(rf_rd2),
    .we(rf_we), .wa(rf_wa), .wd(rf_wd)
  );

  // ---- operand forwarding from the in-flight WB (older than the RF write) ----
  // WB writes into the RF at this same posedge, so its data is not yet in
  // regs[] when DE reads combinationally. WRITE_FIRST forwards it; we also
  // forward wb_val explicitly here so every WB source (ALU, load, MAC, MD) is
  // visible to a back-to-back consumer in DE.
  wire [XLEN-1:0] wb_result = wb_val;
  wire fwd_rs1 = wb_valid && wb_rd_we && (wb_rd != 5'd0) && (wb_rd == rs1);
  wire fwd_rs2 = wb_valid && wb_rd_we && (wb_rd != 5'd0) && (wb_rd == rs2);
  wire [XLEN-1:0] op_rs1 = fwd_rs1 ? wb_result : rf_rd1;
  wire [XLEN-1:0] op_rs2 = fwd_rs2 ? wb_result : rf_rd2;

  // ==========================================================================
  // DE : decode -> control signals
  // ==========================================================================
  alu_op_e   alu_op;
  logic      alu_use_imm;             // second ALU operand is an immediate
  logic [XLEN-1:0] alu_b_imm;
  logic      is_branch, is_jal, is_jalr, is_lui, is_auipc;
  logic      is_load, is_store, is_op, is_opimm, is_system, is_mext;
  logic      is_csr;                  // a Zicsr CSRRW/S/C (register or immediate)
  logic      is_three_sipp_em;               // the specialty custom-0 op
  logic      is_amo;                  // A-extension (LR/SC/AMO<op>.W)
  br_op_e    br_op;
  logic      wr_rd;                   // instruction writes a GPR
  logic      illegal;

  always_comb begin
    alu_op      = ALU_ADD;
    alu_use_imm = 1'b0;
    alu_b_imm   = imm_i;
    is_branch   = 1'b0; is_jal = 1'b0; is_jalr = 1'b0;
    is_lui      = 1'b0; is_auipc = 1'b0;
    is_load     = 1'b0; is_store = 1'b0; is_op = 1'b0; is_opimm = 1'b0;
    is_system   = 1'b0; is_mext = 1'b0; is_three_sipp_em = 1'b0; is_csr = 1'b0;
    is_amo      = 1'b0;
    br_op       = BR_NONE;
    wr_rd       = 1'b0;
    illegal     = 1'b0;

    unique case (opcode)
      OP_LUI: begin
        is_lui = 1'b1; wr_rd = 1'b1;
        alu_op = ALU_PASS_B; alu_use_imm = 1'b1; alu_b_imm = imm_u;
      end
      OP_AUIPC: begin
        is_auipc = 1'b1; wr_rd = 1'b1;
        alu_op = ALU_ADD; alu_use_imm = 1'b1; alu_b_imm = imm_u;
      end
      OP_JAL: begin
        is_jal = 1'b1; wr_rd = 1'b1;
      end
      OP_JALR: begin
        is_jalr = 1'b1; wr_rd = 1'b1;
      end
      OP_BRANCH: begin
        is_branch = 1'b1;
        unique case (funct3)
          3'b000: br_op = BR_EQ;  3'b001: br_op = BR_NE;
          3'b100: br_op = BR_LT;  3'b101: br_op = BR_GE;
          3'b110: br_op = BR_LTU; 3'b111: br_op = BR_GEU;
          default: illegal = 1'b1;
        endcase
      end
      OP_LOAD: begin
        is_load = 1'b1; wr_rd = 1'b1;
        alu_op = ALU_ADD; alu_use_imm = 1'b1; alu_b_imm = imm_i;
        // RV32 has no LD/LWU, so funct3 011/110/111 are illegal widths.
        if (funct3 == 3'b011 || funct3 == 3'b110 || funct3 == 3'b111) illegal = 1'b1;
      end
      OP_STORE: begin
        is_store = 1'b1;
        alu_op = ALU_ADD; alu_use_imm = 1'b1; alu_b_imm = imm_s;
        // RV32 has no SD, so only SB/SH/SW (000/001/010) are legal widths.
        if (funct3[2] || funct3 == 3'b011) illegal = 1'b1;
      end
      OP_OPIMM: begin
        is_opimm = 1'b1; wr_rd = 1'b1; alu_use_imm = 1'b1; alu_b_imm = imm_i;
        unique case (funct3)
          3'b000: alu_op = ALU_ADD;                       // ADDI
          3'b010: alu_op = ALU_SLT;                       // SLTI
          3'b011: alu_op = ALU_SLTU;                      // SLTIU
          3'b100: alu_op = ALU_XOR;                       // XORI
          3'b110: alu_op = ALU_OR;                        // ORI
          3'b111: alu_op = ALU_AND;                       // ANDI
          // RV32 shift-immediates encode shamt in instr[24:20]; the whole of
          // funct7 is reserved (SRAI only sets bit 5), so a set shamt[5] or any
          // other reserved funct7 bit is an illegal instruction, not a shift by
          // an aliased amount.
          3'b001: begin                                    // SLLI
            alu_op = ALU_SLL;
            if (funct7 != 7'b0000000) illegal = 1'b1;
          end
          3'b101: begin                                    // SRAI/SRLI
            if (funct7[5]) alu_op = ALU_SRA; else alu_op = ALU_SRL;
            if (funct7 != 7'b0000000 && funct7 != 7'b0100000) illegal = 1'b1;
          end
          default: illegal = 1'b1;
        endcase
      end
      OP_OP: begin
        wr_rd = 1'b1;
        if (funct7 == 7'b0000001) begin                   // M extension
          is_mext = 1'b1;
        end else begin
          is_op = 1'b1;
          // Only ADD/SUB and SRL/SRA use funct7 bit 5; every other RV32I
          // R-type requires funct7 == 0. A reserved funct7 is an illegal
          // instruction (it is where the B/Zb* extensions live, which this
          // core does not implement), not an aliased ALU op.
          unique case (funct3)
            3'b000: begin
              if (funct7[5]) alu_op = ALU_SUB; else alu_op = ALU_ADD;
              if (funct7 != 7'b0000000 && funct7 != 7'b0100000) illegal = 1'b1;
            end
            3'b001: begin alu_op = ALU_SLL;  if (funct7 != 7'b0) illegal = 1'b1; end
            3'b010: begin alu_op = ALU_SLT;  if (funct7 != 7'b0) illegal = 1'b1; end
            3'b011: begin alu_op = ALU_SLTU; if (funct7 != 7'b0) illegal = 1'b1; end
            3'b100: begin alu_op = ALU_XOR;  if (funct7 != 7'b0) illegal = 1'b1; end
            3'b101: begin
              if (funct7[5]) alu_op = ALU_SRA; else alu_op = ALU_SRL;
              if (funct7 != 7'b0000000 && funct7 != 7'b0100000) illegal = 1'b1;
            end
            3'b110: begin alu_op = ALU_OR;   if (funct7 != 7'b0) illegal = 1'b1; end
            3'b111: begin alu_op = ALU_AND;  if (funct7 != 7'b0) illegal = 1'b1; end
            default: illegal = 1'b1;
          endcase
        end
      end
      OP_THREE_SIPP_EM: begin
        // custom-0: dot-product + matrix-tile specialty.
        //   funct3 0 PDOT / 1 PDOTA / 2 PDOT16 / 3 PDOT16A  -> write rd
        //   funct3 4 POPA (outer-product accumulate)        -> ACC only, no rd
        //   funct3 5 ACCRD (read ACC[rs1])                  -> write rd
        //   funct3 6 ACCCLR (zero ACC)                      -> ACC only, no rd
        is_three_sipp_em = 1'b1;
        wr_rd = (funct3 != 3'b100) && (funct3 != 3'b110);
      end
      OP_AMO: begin
        // A-extension: LR.W / SC.W / AMO<op>.W. funct3 must be 010 (word). All
        // three forms write rd (LR->loaded word, SC->0/1, AMO->original word).
        if (funct3 == 3'b010 && amo_valid) begin
          is_amo = 1'b1; wr_rd = 1'b1;
        end else begin
          illegal = 1'b1;
        end
      end
      OP_SYSTEM: begin
        // Zicsr + the privileged SYSTEM forms this M-mode-only core implements.
        //   funct3 000 : ECALL / EBREAK / MRET / WFI (handled by the trap unit)
        //   funct3 1,2,3 : CSRRW / CSRRS / CSRRC        (rs1 is a register)
        //   funct3 5,6,7 : CSRRWI / CSRRSI / CSRRCI     (rs1 field is uimm[4:0])
        is_system = 1'b1;
        unique case (funct3)
          3'b000: begin
            // only the four zero-funct3 forms above are defined here
            if (!(de_instr[31:20] == 12'h000 ||     // ECALL
                  de_instr[31:20] == 12'h001 ||     // EBREAK
                  de_instr[31:20] == 12'h302 ||     // MRET
                  de_instr[31:20] == 12'h105))      // WFI (NOP in this core)
              illegal = 1'b1;
          end
          3'b100:  illegal = 1'b1;                  // no such SYSTEM encoding
          default: begin is_csr = 1'b1; wr_rd = 1'b1; end
        endcase
      end
      OP_FENCE: begin
        // FENCE / FENCE.I : NOP in this in-order single-hart core.
      end
      default: illegal = 1'b1;
    endcase
  end

  // An illegal 16-bit (RVC) encoding reaches DE as a NOP placeholder flagged by
  // de_ill_c; fold it into the decoder's own illegal-instruction signal.
  wire illegal_any = illegal || de_ill_c;

  // ==========================================================================
  // DE : EXECUTE — ALU
  // ==========================================================================
  wire [XLEN-1:0] alu_a =
        is_auipc ? de_pc :
        is_lui   ? 32'd0 : op_rs1;
  wire [XLEN-1:0] alu_b = alu_use_imm ? alu_b_imm : op_rs2;
  wire [XLEN-1:0] alu_y;
  three_sipp_esr_alu u_alu (.op(alu_op), .a(alu_a), .b(alu_b), .y(alu_y));

  // ==========================================================================
  // DE : EXECUTE — 3-SIPP-EM DOT-PRODUCT MAC tree (the specialty)
  // Four signed 8x8 products of the packed lanes of rs1 and rs2, reduced in a
  // balanced adder tree. PDOTA adds the current rd value (multiply-accumulate).
  // ==========================================================================
  wire signed [7:0] a0 = op_rs1[7:0],   a1 = op_rs1[15:8];
  wire signed [7:0] a2 = op_rs1[23:16], a3 = op_rs1[31:24];
  wire signed [7:0] b0 = op_rs2[7:0],   b1 = op_rs2[15:8];
  wire signed [7:0] b2 = op_rs2[23:16], b3 = op_rs2[31:24];
  wire signed [15:0] p0 = a0 * b0;
  wire signed [15:0] p1 = a1 * b1;
  wire signed [15:0] p2 = a2 * b2;
  wire signed [15:0] p3 = a3 * b3;
  // balanced tree: (p0+p1) + (p2+p3), sign-extended to 32 bits
  wire signed [31:0] dot_sum =
        $signed({{16{p0[15]}}, p0}) + $signed({{16{p1[15]}}, p1}) +
        $signed({{16{p2[15]}}, p2}) + $signed({{16{p3[15]}}, p3});
  // ---- WIDENED int16 2-lane MAC path (funct3=2 PDOT16, funct3=3 PDOT16A) -----
  // Two signed 16x16 products (a genuinely wider multiplier than the 8x8 lanes
  // above) reduced to a 33-bit sum, then sign-extended to 32 for writeback.
  wire signed [15:0] h0 = op_rs1[15:0], h1 = op_rs1[31:16];  // rs1 low/high half
  wire signed [15:0] g0 = op_rs2[15:0], g1 = op_rs2[31:16];  // rs2 low/high half
  wire signed [31:0] q0 = h0 * g0;                            // 16x16 -> 32
  wire signed [31:0] q1 = h1 * g1;
  // 33-bit intermediate so the two 32-bit products cannot overflow the reduction;
  // the architectural result is the low 32 bits (matches C int accumulation).
  wire signed [32:0] dot16_sum =
        $signed({q0[31], q0}) + $signed({q1[31], q1});

  // ==========================================================================
  // DE : MATRIX-TILE ENGINE — 4x4 int32 accumulator file + outer-product MAC.
  // ACC is a persistent 16-element int32 register file (row i, col j -> i*4+j).
  // POPA (funct3=4) performs a rank-1 outer-product accumulate: it multiplies
  // the 4 signed int8 lanes of rs1 (column vector A[:,k]) by the 4 signed int8
  // lanes of rs2 (row vector B[k,:]) forming a 4x4 grid of signed 8x8 products
  // and adds each into its ACC cell. A full 4x4 tile multiply is four POPA ops
  // (one per shared K-index). ACCCLR (funct3=6) zeros ACC; ACCRD (funct3=5)
  // reads ACC[rs1[3:0]] into rd.
  // ==========================================================================
  logic signed [31:0] acc [0:15];        // 4x4 int32 accumulator file
  integer ai;
  initial for (ai = 0; ai < 16; ai = ai + 1) acc[ai] = 32'sd0;

  // reuse the already-declared signed byte lanes a0..a3 (rs1) and b0..b3 (rs2).
  // 4x4 grid of signed 8x8 products: pp[i][j] = ai * bj, sign-extended to 32.
  wire signed [7:0] col_lane [0:3];
  wire signed [7:0] row_lane [0:3];
  assign col_lane[0] = a0; assign col_lane[1] = a1;
  assign col_lane[2] = a2; assign col_lane[3] = a3;
  assign row_lane[0] = b0; assign row_lane[1] = b1;
  assign row_lane[2] = b2; assign row_lane[3] = b3;

  // next-state ACC for a POPA commit (each cell += its outer product term).
  wire signed [31:0] acc_next [0:15];
  genvar gi, gj;
  generate
    for (gi = 0; gi < 4; gi = gi + 1) begin : g_row
      for (gj = 0; gj < 4; gj = gj + 1) begin : g_col
        wire signed [15:0] pp = col_lane[gi] * row_lane[gj];   // 8x8 -> 16
        assign acc_next[gi*4+gj] = acc[gi*4+gj] + $signed({{16{pp[15]}}, pp});
      end
    end
  endgenerate

  // ACCRD read-out: ACC element selected by the low 4 bits of rs1.
  wire [3:0] acc_sel = op_rs1[3:0];
  wire [XLEN-1:0] acc_rd_val = acc[acc_sel];

  // PDOTA accumulates into the prior rd value (read as op via rs2? no — rd).
  // rd is read through the RF read port by aliasing: we need rd_old. Provide it
  // via a dedicated read using rs1? To keep the 2-read-port RF, PDOTA uses the
  // forwarded/architectural value of rd read on a third path below.
  wire [XLEN-1:0] rd_old;
  wire [XLEN-1:0] three_sipp_em_y =
        (funct3 == 3'b001) ? (dot_sum + $signed(rd_old))     :  // PDOTA  (int8 MAC)
        (funct3 == 3'b010) ?  dot16_sum[31:0]                :  // PDOT16 (int16)
        (funct3 == 3'b011) ? (dot16_sum[31:0] + rd_old)      :  // PDOT16A(int16 MAC)
        (funct3 == 3'b101) ?  acc_rd_val                     :  // ACCRD  (read ACC[rs1])
                             dot_sum;                            // PDOT   (int8)

  // Which custom-0 funct3 encodings write a GPR. POPA (4) and ACCCLR (6) update
  // the accumulator file only and must NOT write rd (so an assembler-chosen rd
  // like x0/x3 is left untouched); the dot-product forms (0..3) and ACCRD (5) do.
  wire three_sipp_em_wr_rd = (funct3 != 3'b100) && (funct3 != 3'b110);
  // POPA / ACCCLR commit conditions (a live, non-stalled three_sipp_em op in DE).
  wire is_popa    = is_three_sipp_em && (funct3 == 3'b100);
  wire is_accclr  = is_three_sipp_em && (funct3 == 3'b110);

  // rd_old for PDOTA: read architectural rd, with WB forwarding.
  // A tiny dedicated async read of regs[rd] via a shadow — implemented by a
  // third read using the RF is not available, so mirror the RF contents.
  // Simplicity: maintain a shadow copy of the register file for the rd read.
  logic [XLEN-1:0] shadow_regs [0:31];
  integer si;
  initial for (si = 0; si < 32; si = si + 1) shadow_regs[si] = 32'd0;
  wire fwd_rd = wb_valid && wb_rd_we && (wb_rd != 5'd0) && (wb_rd == rd);
  assign rd_old = (rd == 5'd0) ? 32'd0 : (fwd_rd ? wb_result : shadow_regs[rd]);

  // ==========================================================================
  // DE : branch / jump resolution
  // ==========================================================================
  wire [XLEN-1:0] cmp_a = op_rs1;
  wire [XLEN-1:0] cmp_b = op_rs2;
  logic branch_taken;
  always_comb begin
    unique case (br_op)
      BR_EQ : branch_taken = (cmp_a == cmp_b);
      BR_NE : branch_taken = (cmp_a != cmp_b);
      BR_LT : branch_taken = ($signed(cmp_a) <  $signed(cmp_b));
      BR_GE : branch_taken = ($signed(cmp_a) >= $signed(cmp_b));
      BR_LTU: branch_taken = (cmp_a <  cmp_b);
      BR_GEU: branch_taken = (cmp_a >= cmp_b);
      default: branch_taken = 1'b0;
    endcase
  end

  wire [XLEN-1:0] jalr_target = (op_rs1 + imm_i) & ~32'd1;
  wire [XLEN-1:0] br_target   = de_pc + imm_b;
  wire [XLEN-1:0] jal_target  = de_pc + imm_j;

  // ==========================================================================
  // DE : data-memory address / store data (AGU)
  // ==========================================================================
  // Full sub-word + HARDWARE-MISALIGNED support via the family 2-beat recipe.
  // Because the memories are single-cycle (data returns in the DE cycle), the
  // access is performed IN the DE stage. A misaligned access that crosses a
  // word boundary (word at off!=0, or half at off==3) is done over TWO cycles:
  // beat 1 reads/writes the low word at the aligned address (front end frozen
  // via mem_beat_stall); beat 2 reads/writes the high word at aligned+4. Loads
  // assemble {word1,word0} >> off*8 then width-extract; stores place the store
  // magnitude in an 8-byte window at the byte offset, low word on beat 1, high
  // word on beat 2.
  // Own adder for load/store addresses: the data-RAM address is a half-cycle
  // path, so keep it out of the ALU result mux.  Equals alu_y for loads/stores.
  (* keep = "true" *) wire [XLEN-1:0] mem_addr = op_rs1 + alu_b_imm;
  wire [1:0]      mem_off  = mem_addr[1:0];      // byte offset within the word
  wire [XLEN-1:0] mem_addr_al = {mem_addr[XLEN-1:2], 2'b00};   // word-aligned base

  // 2-beat state (registered): beat2==1 means DE is driving the 2nd beat.
  logic        beat2;
  logic [31:0] ld_w0;                            // captured low word (beat 1)

  // A misaligned (boundary-crossing) access. mem_active gates on a real access.
  // An illegal width traps instead of accessing memory, so gate on !illegal.
  wire mem_access = de_valid && !illegal_any && (is_load || is_store);
  wire mem_mis =
      mem_access &&
      ( (funct3 == 3'b010 && mem_off != 2'b00) ||          // word, off != 0
        ((funct3 == 3'b001 || funct3 == 3'b101) && mem_off == 2'b11) ); // half at 3

  // Freeze one extra cycle for the 1st of the two misaligned beats.
  wire mem_beat_stall = mem_mis && !beat2;

  // ---- store byte-enable + data window (8-byte window at the byte offset) ---
  // Store magnitude, right-justified, then shifted into the 64-bit window.
  logic [31:0] st_raw;
  always_comb begin
    unique case (funct3)
      3'b000:  st_raw = {24'b0, op_rs2[7:0]};    // SB
      3'b001:  st_raw = {16'b0, op_rs2[15:0]};   // SH
      default: st_raw = op_rs2;                  // SW
    endcase
  end
  wire [63:0] st_win = ({32'b0, st_raw}) << {mem_off, 3'b000};
  wire [7:0]  be_all = (funct3 == 3'b000) ? 8'h01 :
                       (funct3 == 3'b001) ? 8'h03 : 8'h0F;
  wire [7:0]  be_win = be_all << mem_off;

  // ==========================================================================
  // DE : A-extension (atomics) datapath
  // ==========================================================================
  // AMO addresses a full aligned word at rs1 (no immediate). Reservation is a
  // single-hart valid+address register set by LR.W and cleared by any store.
  wire [XLEN-1:0] amo_addr = {op_rs1[XLEN-1:2], 2'b00};

  logic            resv_valid;               // LR reservation is live
  logic [XLEN-1:0] resv_addr;                // reserved word address
  // SC.W succeeds only if the reservation is still valid and matches this addr.
  wire sc_ok = is_sc && resv_valid && (resv_addr == amo_addr);

  // AMO<op> read-modify-write is a 2-beat access: beat0 reads M[rs1] into amo_ld
  // (front end frozen), beat1 writes the computed result back. amo_beat==1 means
  // DE is driving the 2nd (write) beat.
  logic            amo_beat;                 // 0 = read beat, 1 = write beat
  logic [31:0]     amo_ld;                   // captured original memory word
  wire amo_rmw_active = de_valid && is_amo_rmw && !de_stall_nonmem;
  // Freeze one cycle for the read beat of the RMW (write beat drives next cycle).
  wire amo_beat_stall = amo_rmw_active && !amo_beat;

  // computed AMO result op(amo_ld, rs2), written on the 2nd beat.
  logic [31:0] amo_res;
  always_comb begin
    unique case (amo_f5)
      5'b00001: amo_res = op_rs2;                                              // SWAP
      5'b00000: amo_res = amo_ld + op_rs2;                                     // ADD
      5'b00100: amo_res = amo_ld ^ op_rs2;                                     // XOR
      5'b01100: amo_res = amo_ld & op_rs2;                                     // AND
      5'b01000: amo_res = amo_ld | op_rs2;                                     // OR
      5'b10000: amo_res = ($signed(amo_ld) < $signed(op_rs2)) ? amo_ld : op_rs2; // MIN
      5'b10100: amo_res = ($signed(amo_ld) > $signed(op_rs2)) ? amo_ld : op_rs2; // MAX
      5'b11000: amo_res = (amo_ld < op_rs2) ? amo_ld : op_rs2;                 // MINU
      5'b11100: amo_res = (amo_ld > op_rs2) ? amo_ld : op_rs2;                 // MAXU
      default:  amo_res = op_rs2;
    endcase
  end

  // Data-memory request: beat 1 at aligned base, beat 2 at aligned base + 4.
  wire [XLEN-1:0] dmem_addr_beat = mem_addr_al + (beat2 ? 32'd4 : 32'd0);
  wire            do_access = mem_access && !de_stall_nonmem;
  // gate an AMO memory access on a live AMO instruction not otherwise stalled.
  wire            amo_go = de_valid && is_amo && !de_stall_nonmem;

  // Address: AMO uses the aligned rs1 word; plain load/store use the 2-beat base.
  assign dmem_addr  = is_amo ? amo_addr : dmem_addr_beat;
  // Reads: plain load, OR AMO read (LR.W always, AMO<op> read beat).
  assign dmem_re    = (do_access && is_load) ||
                      (amo_go && (is_lr || (is_amo_rmw && !amo_beat)));
  // Writes: plain store, OR SC-success, OR AMO<op> write beat.
  assign dmem_we    = (do_access && is_store) ||
                      (amo_go && ((is_sc && sc_ok) || (is_amo_rmw && amo_beat)));
  assign dmem_be    = is_amo    ? 4'b1111 :
                      is_store  ? (beat2 ? be_win[7:4] : be_win[3:0]) : 4'b0000;
  // AMO write data: SC stores rs2; AMO<op> stores the computed result.
  assign dmem_wdata = is_amo ? (is_sc ? op_rs2 : amo_res)
                             : (beat2 ? st_win[63:32] : st_win[31:0]);

  // ==========================================================================
  // DE : load result assembly — {word1,word0} >> off*8, then width-extract.
  // On beat 2 the low word was captured into ld_w0; the high word is on the bus
  // this cycle. For an aligned/single-beat load, word0 is the bus word (off
  // still shifts within the single word for aligned sub-word accesses).
  // ==========================================================================
  wire [63:0] ld_comb = beat2 ? {dmem_rdata, ld_w0} : {32'b0, dmem_rdata};
  wire [63:0] ld_sh   = ld_comb >> {mem_off, 3'b000};
  wire [7:0]  lb_byte = ld_sh[7:0];
  wire [15:0] lh_half = ld_sh[15:0];
  logic [XLEN-1:0] load_ext;
  always_comb begin
    unique case (funct3)
      3'b000:  load_ext = {{24{lb_byte[7]}},  lb_byte};   // LB
      3'b001:  load_ext = {{16{lh_half[15]}}, lh_half};   // LH
      3'b100:  load_ext = {24'd0, lb_byte};               // LBU
      3'b101:  load_ext = {16'd0, lh_half};               // LHU
      default: load_ext = ld_sh[31:0];                    // LW
    endcase
  end

  // Beat FSM: capture the low word on the 1st misaligned beat; advance to beat2.
  // Also drives the AMO<op> RMW read->write beat and the LR/SC reservation.
  always_ff @(posedge clk) begin
    if (rst) begin
      beat2      <= 1'b0;
      ld_w0      <= 32'b0;
      amo_beat   <= 1'b0;
      amo_ld     <= 32'b0;
      resv_valid <= 1'b0;
      resv_addr  <= 32'b0;
    end else begin
      if (mem_beat_stall) ld_w0 <= dmem_rdata;  // capture low word (beat 1)
      beat2 <= mem_beat_stall;                  // next cycle drives the 2nd beat

      // ---- AMO<op> RMW: capture original word on the read beat, then advance --
      if (amo_beat_stall) amo_ld <= dmem_rdata; // capture M[rs1] (read beat)
      amo_beat <= amo_beat_stall;               // next cycle drives the write beat

      // ---- LR/SC reservation (single hart) ----------------------------------
      // LR.W sets the reservation to the accessed word address. Any committing
      // store to memory clears it (SC-success, AMO<op> write, or a plain store).
      if (de_valid && !de_stall_nonmem) begin
        if (is_lr) begin
          resv_valid <= 1'b1;
          resv_addr  <= amo_addr;
        end else if (is_sc) begin
          // SC (success or fail) always clears the reservation.
          resv_valid <= 1'b0;
        end
      end
      // A plain store or an AMO<op> write beat also clears any live reservation.
      if ((do_access && is_store) ||
          (amo_go && is_amo_rmw && amo_beat)) begin
        resv_valid <= 1'b0;
      end
    end
  end

`ifdef RISCV_FORMAL
  // ---- RVFI memory masks for the committing access (DE view) ----------------
  // Byte mask within the aligned word for the access width at the byte offset.
  // (For the boundary-crossing misaligned 2-beat path these low-word masks are
  // the committed first-beat bytes; see the single-channel note in the module
  // header comment. The RVFI test program uses aligned accesses.)
  wire [3:0] rvfi_wmask_de = is_store ? be_win[3:0] : 4'b0000;
  logic [3:0] rvfi_rmask_de;
  always_comb begin
    if (is_load) begin
      unique case (funct3)
        3'b000, 3'b100: rvfi_rmask_de = 4'b0001 << mem_off;             // LB/LBU
        3'b001, 3'b101: rvfi_rmask_de = (mem_off[1] ? 4'b1100 : 4'b0011); // LH/LHU
        default:        rvfi_rmask_de = 4'b1111;                        // LW
      endcase
    end else rvfi_rmask_de = 4'b0000;
  end
`endif

  // ---- A-extension writeback value -----------------------------------------
  // LR.W -> the loaded word (bus this cycle). SC.W -> 0 (success) / 1 (fail).
  // AMO<op>.W -> the ORIGINAL memory word (captured into amo_ld on the read
  // beat, still valid on the write beat).
  wire [XLEN-1:0] amo_wb =
        is_lr ? dmem_rdata                       :   // LR.W: loaded word
        is_sc ? (sc_ok ? 32'd0 : 32'd1)          :   // SC.W: 0 ok / 1 fail
                amo_ld;                              // AMO<op>: original word

  // ==========================================================================
  // DE : Zicsr + machine-mode trap unit
  // ==========================================================================
  // The CSR file itself is the shared three_sipp_esr_csr leaf cell (same M-mode
  // register set and trap/MRET semantics as the rest of the family). 3-SIPP-EM
  // drives it from DE, which is where this core executes: the CSR is read
  // combinationally (pre-write, as the spec requires) and written in the same
  // cycle the instruction commits.
  wire [11:0] csr_num  = de_instr[31:20];
  wire        is_ecall  = is_system && (funct3 == 3'b000) && (csr_num == 12'h000);
  wire        is_ebreak = is_system && (funct3 == 3'b000) && (csr_num == 12'h001);
  wire        is_mret   = is_system && (funct3 == 3'b000) && (csr_num == 12'h302);

  // CSRRWI/SI/CI (funct3[2]) take uimm[4:0] from the rs1 field instead of x[rs1].
  wire [XLEN-1:0] csr_src = funct3[2] ? {27'd0, rs1} : op_rs1;
  logic [XLEN-1:0] csr_rdata, csr_wval;
  always_comb begin
    unique case (funct3[1:0])
      2'b01:   csr_wval = csr_src;                  // CSRRW / CSRRWI
      2'b10:   csr_wval = csr_rdata |  csr_src;     // CSRRS / CSRRSI
      default: csr_wval = csr_rdata & ~csr_src;     // CSRRC / CSRRCI
    endcase
  end
  // CSRRS/CSRRC with a zero rs1 field (or uimm 0) must not write the CSR.
  wire csr_no_write = (funct3[1:0] != 2'b01) && (rs1 == 5'd0);
  // mstatus is WARL and this core has machine mode only: MPP can hold no value
  // but M (11), and MPRV (which selects the privilege of data accesses) has no
  // meaning. Force both on the write path so software reads back what the
  // hardware actually implements.
  wire [XLEN-1:0] csr_wval_warl =
        (csr_num == CSR_MSTATUS) ? ((csr_wval & ~32'h0002_1800) | 32'h0000_1800)
                                 : csr_wval;

  // Exceptions raised in DE. 3-SIPP-EM services misaligned data accesses in
  // hardware (the 2-beat path above), so the only architectural exceptions are
  // illegal instruction, ECALL and EBREAK. An illegal 16-bit (RVC) encoding
  // reaches DE as a NOP placeholder flagged by de_ill_c.
  wire de_exc = de_valid && !de_stall && (illegal_any || is_ecall || is_ebreak);
  wire [3:0]      exc_cause = illegal_any ? 4'd2  :  // illegal instruction
                              is_ecall    ? 4'd11 :  // environment call from M
                                            4'd3;    // breakpoint
  // mtval: the faulting instruction word for a 32-bit illegal encoding; 0 for
  // an illegal compressed one (permitted, and the placeholder is not the real
  // encoding); 0 for ECALL; the PC for EBREAK.
  wire [XLEN-1:0] exc_tval  = (de_ill_c || (is_ecall && !illegal)) ? 32'd0 :
                              illegal  ? de_instr : de_pc;
  // an instruction that commits normally (no trap) — CSR writes and MRET
  wire de_commit_ok  = de_valid && !de_stall && !de_exc;
  wire csr_commit_we = de_commit_ok && is_csr && !csr_no_write;
  wire mret_commit   = de_commit_ok && is_mret;

  wire [XLEN-1:0] mtvec_val, mepc_val;
  three_sipp_esr_csr #(
    // 3-SIPP-EM's true ISA: RV32 I + M + A (LR/SC/AMO.W) + C (RVC fetch) and the
    // custom-0 dot-product/matrix extension, advertised in the X bit.
    .MISA_VAL((32'b01 << 30) | (1 << 0) /*A*/ | (1 << 2) /*C*/ |
              (1 << 8) /*I*/ | (1 << 12) /*M*/ | (1 << 23) /*X*/)
  ) u_csr (
    .clk(clk), .rst(rst),
    .csr_addr(csr_num), .csr_rdata(csr_rdata),
    .csr_we(csr_commit_we), .csr_wdata(csr_wval_warl),
    .priv_o(), .fetch_m_o(), .data_m_o(), .mmwp_o(), .pmpcfg_o(), .pmpaddr_o(),
    .trap_set(de_exc), .trap_cause(exc_cause), .trap_interrupt(1'b0),
    .trap_epc(de_pc), .trap_tval(exc_tval), .mret(mret_commit),
    .retire(instret_ev),
    .ev_branch(1'b0), .ev_brtaken(1'b0), .ev_load(1'b0), .ev_store(1'b0),
    .irq_timer(1'b0), .irq_soft(1'b0), .irq_ext(1'b0),
    .mtvec_o(mtvec_val), .mepc_o(mepc_val), .irq_req(), .irq_cause()
  );
  // Exceptions vector to mtvec BASE in both direct and vectored mode.
  wire [XLEN-1:0] trap_target = {mtvec_val[XLEN-1:2], 2'b00};

  // ==========================================================================
  // DE : compute the result to carry to WB (any source)
  // ==========================================================================
  // JAL/JALR link = address of the following instruction (pc + width). Width is
  // 2 for a compressed (C.JAL/C.JALR) form, 4 otherwise.
  wire [XLEN-1:0] link_val = de_pc + (de_is_comp ? 32'd2 : 32'd4);
  logic [XLEN-1:0] de_result;
  always_comb begin
    if (is_amo)                 de_result = amo_wb;
    else if (is_load)           de_result = load_ext;
    else if (is_jal || is_jalr) de_result = link_val;
    else if (is_three_sipp_em)         de_result = three_sipp_em_y;
    else if (is_csr)            de_result = csr_rdata;   // rd = old CSR value
    else                        de_result = alu_y;   // ALU / LUI / AUIPC
  end

  // ==========================================================================
  // DE : hazards & stalls
  // ==========================================================================
  // Load-use: instruction in WB is a load writing rd, and the instruction now in
  // DE reads that rd. WB's load data is forwarded (wb_result handles rs1/rs2),
  // so a dedicated stall is not required; forwarding covers it. We keep a stall
  // only for the M-extension multi-cycle op.
  assign load_use_stall = 1'b0;

  // M-extension: launch in DE, stall the front end until done, write result in
  // the following WB. While inflight, DE holds.
  wire md_launch = de_valid && !md_inflight && is_mext;

  // funct3 -> md_op mapping
  always_comb begin
    unique case (funct3)
      3'b000: md_op = MD_MUL;   3'b001: md_op = MD_MULH;
      3'b010: md_op = MD_MULHSU;3'b011: md_op = MD_MULHU;
      3'b100: md_op = MD_DIV;   3'b101: md_op = MD_DIVU;
      3'b110: md_op = MD_REM;   default: md_op = MD_REMU;
    endcase
  end
  assign md_start = md_launch;
  three_sipp_esr_muldiv u_md (
    .clk(clk), .rst(rst), .start(md_start), .op(md_op),
    .a(op_rs1), .b(op_rs2), .busy(md_busy), .done(md_done), .result(md_result)
  );

  // Non-memory stall sources (muldiv interlock). Used to gate the memory access
  // enable so we do not issue a load/store while the front end is frozen by an
  // unrelated multi-cycle op.
`ifdef FORMAL_SLANG
  assign de_stall_nonmem = (is_mext && !md_inflight) ? 1'b1
                         : md_inflight               ? !md_done
                         : load_use_stall;
`else
  wire de_stall_nonmem = (is_mext && !md_inflight) ? 1'b1
                       : md_inflight               ? !md_done
                       : load_use_stall;
`endif

  // DE stalls on a non-memory interlock OR on the 1st beat of a misaligned
  // 2-beat data access OR on the read beat of an AMO<op> RMW (the write beat is
  // driven the following cycle).
  //
  // DEBUG freeze: while parked in debug mode the front end is frozen so nothing
  // fetches or retires. dbg_freeze is 0 in a non-debug (compliance/SoC) build.
  assign de_stall = de_stall_nonmem || mem_beat_stall || amo_beat_stall
`ifdef RISCV_DEBUG
                    || dbg_freeze
`endif
                    ;

  // ==========================================================================
  // DE : control redirect (taken branch / jump)
  // ==========================================================================
  // A trap (vector to mtvec) and MRET (return to mepc) are control transfers
  // out of DE just like a taken branch, and use the same redirect path.
  wire de_xfer = de_valid && !de_stall &&
        ((is_branch && branch_taken) || is_jal || is_jalr || de_exc || is_mret);
  // flush only if fetch did not already go to the right place
  wire pred_ok = x_pred && !de_exc && (is_jal || (is_jalr && jalr_target == x_pred_target));
  assign de_redirect = de_xfer && !pred_ok;
  assign de_target =
        de_exc  ? trap_target :
        is_mret ? mepc_val    :
        is_jalr ? jalr_target :
        is_jal  ? jal_target  : br_target;

  // Architectural next-PC of the instruction committing from DE this cycle:
  // its redirect target if it transfers control, else PC + its own length.
  wire [XLEN-1:0] de_pc_next = de_xfer ? de_target
                             : de_pc + (de_is_comp ? 32'd2 : 32'd4);

  // ==========================================================================
  // Stage 3 : WB — register writeback (value already finalised in DE)
  // ==========================================================================
`ifdef RISCV_DEBUG
  // While parked in debug mode the pipeline is frozen, so wb_valid cannot fire.
  // An abstract-command GPR WRITE drives the real regfile through this same port
  // (dbg_rf_we is only ever asserted while halted, so it never races a commit).
  assign rf_we = dbg_rf_we ? 1'b1
                          : (wb_valid && wb_rd_we && (wb_rd != 5'd0));
  assign rf_wa = dbg_rf_we ? dbg_rf_wa : wb_rd;
  assign rf_wd = dbg_rf_we ? dbg_rf_wd : wb_val;
`else
  assign rf_we = wb_valid && wb_rd_we && (wb_rd != 5'd0);
  assign rf_wa = wb_rd;
  assign rf_wd = wb_val;
`endif

  // retire trace mirrors WB
  assign retire_valid   = wb_valid;
  assign retire_pc      = wb_pc;
  assign retire_instr   = wb_instr;
  assign retire_rd_we   = wb_valid && wb_rd_we && (wb_rd != 5'd0);
  assign retire_rd      = wb_rd;
  assign retire_rd_val  = wb_val;

  // ==========================================================================
  // Sequential state
  // ==========================================================================
  // whether DE will produce a live (committing) instruction this cycle
  wire de_commits = de_valid && !de_stall;

  always_ff @(posedge clk) begin
    if (rst) begin
      pc          <= RESET_PC;
      de_valid    <= 1'b0;
      de_pc       <= RESET_PC;
      de_instr    <= 32'h0000_0013;   // NOP
      ras_sp      <= 2'd0;
      x_pred      <= 1'b0;
      de_is_comp  <= 1'b0;
      de_ill_c    <= 1'b0;
      wb_valid    <= 1'b0;
      wb_rd_we    <= 1'b0;
      wb_trap     <= 1'b0;
      md_inflight <= 1'b0;
      straddle    <= 1'b0;
      strad_lo    <= 16'h0;
`ifdef RISCV_FORMAL
      rvfi_order_r <= 64'd0;
`endif
    end else begin
`ifdef RISCV_FORMAL
      // one monotonic order per retirement (each cycle wb_valid is asserted).
      if (wb_valid) rvfi_order_r <= rvfi_order_r + 64'd1;
`endif
      // ---- M-extension interlock bookkeeping ----
      if (md_launch)      md_inflight <= 1'b1;
      else if (md_done)   md_inflight <= 1'b0;

      // ---- default: no WB next cycle unless DE commits or an MD completes ----
      wb_valid <= 1'b0;
      wb_rd_we <= 1'b0;
      wb_trap  <= 1'b0;

      // ---- M-extension completion writes back in the cycle `done` pulses ----
      if (md_inflight && md_done) begin
        wb_valid <= 1'b1;
        wb_pc    <= md_pc;
        wb_instr <= md_instr;
        wb_rd    <= md_rd;
        wb_rd_we <= 1'b1;
        wb_trap  <= 1'b0;
        wb_val   <= md_result;
        if (md_rd != 5'd0) shadow_regs[md_rd] <= md_result;
`ifdef RISCV_FORMAL
        wb_pc_wdata   <= md_pc_next;
        wb_rvfi_rs1   <= md_rvfi_rs1;  wb_rvfi_rs2   <= md_rvfi_rs2;
        wb_rvfi_rs1v  <= md_rvfi_rs1v; wb_rvfi_rs2v  <= md_rvfi_rs2v;
        wb_rvfi_maddr <= 32'd0;
        wb_rvfi_rmask <= 4'd0;         wb_rvfi_wmask <= 4'd0;
        wb_rvfi_mrdata<= 32'd0;        wb_rvfi_mwdata<= 32'd0;
`endif
      end

      // ---- capture MD metadata at launch ----
      if (md_launch) begin
        md_rd    <= rd;
        md_pc    <= de_pc;
        md_instr <= de_instr;
`ifdef RISCV_FORMAL
        md_rvfi_rs1  <= rs1;    md_rvfi_rs2  <= rs2;
        md_rvfi_rs1v <= op_rs1; md_rvfi_rs2v <= op_rs2;
        // an M-ext op is never a control transfer: next PC = PC + length.
        md_pc_next   <= de_pc + (de_is_comp ? 32'd2 : 32'd4);
`endif
      end

      // ---- advance the pipeline when DE is not stalled ----
      if (!de_stall) begin
        // WB latch from the committing DE instruction (non-MD). All result
        // sources (ALU/load/MAC/link) are already finalised as de_result.
        if (de_valid && !is_mext) begin
          wb_valid <= 1'b1;
          wb_pc    <= de_pc;
          wb_instr <= de_instr;
          wb_rd    <= rd;
          // A trapping instruction has no architectural effect: it vectors to
          // mtvec (above) and must not write its rd.
          wb_rd_we <= wr_rd && !de_exc;
          wb_trap  <= de_exc;
          wb_val   <= de_result;
          // shadow register file update for the PDOTA rd_old read path
          if (wr_rd && !de_exc && (rd != 5'd0)) shadow_regs[rd] <= de_result;

          // ---- MATRIX-TILE accumulator file update (POPA / ACCCLR commit) ----
          // A committing POPA folds the rank-1 outer product into ACC; ACCCLR
          // zeros the whole file. Both retire in one cycle in the EXECUTE stage.
          if (is_accclr) begin
            for (int ci = 0; ci < 16; ci = ci + 1) acc[ci] <= 32'sd0;
          end else if (is_popa) begin
            for (int ci = 0; ci < 16; ci = ci + 1) acc[ci] <= acc_next[ci];
          end
`ifdef RISCV_FORMAL
          wb_pc_wdata   <= de_pc_next;
          wb_rvfi_rs1   <= rs1;      wb_rvfi_rs2   <= rs2;
          wb_rvfi_rs1v  <= op_rs1;   wb_rvfi_rs2v  <= op_rs2;
          wb_rvfi_maddr <= {alu_y[XLEN-1:2], 2'b00};
          wb_rvfi_rmask <= rvfi_rmask_de;
          wb_rvfi_wmask <= rvfi_wmask_de;
          wb_rvfi_mrdata<= dmem_rdata;
          wb_rvfi_mwdata<= st_win[31:0];
`endif
        end

        // ---- fetch advance (RVC-aware) ----
`ifdef RISCV_DEBUG
        if (dbg_pc_restore) begin
          // RESUME: restore dpc -> PC and re-fetch from there, honouring any
          // debug-written dpc. The instruction at dpc was held un-executed at
          // halt, so this re-runs it exactly once. DE holds a bubble this cycle.
          pc         <= dpc;
          de_valid   <= 1'b0;
          de_pc      <= dpc;
          de_instr   <= 32'h0000_0013;
          de_is_comp <= 1'b0;
          de_ill_c   <= 1'b0;
          straddle   <= 1'b0;
        end else
`endif
        if (de_redirect) begin
          pc         <= de_target;
          // squash the sequentially-fetched instruction; DE holds a bubble
          de_valid   <= 1'b0;
          de_pc      <= de_target;
          de_instr   <= 32'h0000_0013;
          de_is_comp <= 1'b0;
          de_ill_c   <= 1'b0;
          straddle   <= 1'b0;
        end else if (need_straddle) begin
          // beat 1 of a straddling 32-bit instr: capture low half, refetch next
          // aligned word next cycle, produce a fetch bubble (no DE instruction).
          strad_lo   <= imem_rdata[31:16];
          straddle   <= 1'b1;
          de_valid   <= 1'b0;
          de_pc      <= pc;
          de_instr   <= 32'h0000_0013;
          de_is_comp <= 1'b0;
          de_ill_c   <= 1'b0;
          // hold pc; imem_addr already points at the next word via `straddle`
        end else begin
          de_valid   <= 1'b1;
          de_pc      <= pc;
          de_instr   <= fetched_instr;
          de_is_comp <= c_is_comp && !straddle;   // straddle-combine is 32-bit
          // An illegal 16-bit encoding is fetched as a NOP placeholder, but
          // must still raise an illegal-instruction exception in DE.
          de_ill_c   <= c_is_comp && c_illegal && !straddle;
          // a straddling instr consumed 2 words -> advance pc by 4; else by len.
          pc         <= f_pred ? f_pred_target : straddle ? (pc + 32'd4) : (pc + fetch_incr);
          x_pred        <= f_pred;
          x_pred_target <= f_pred_target;
          if (f_call)     begin ras[ras_sp] <= straddle ? (pc + 32'd4) : (pc + fetch_incr); ras_sp <= ras_sp + 2'd1; end
          else if (f_ret) ras_sp <= ras_sp - 2'd1;
          straddle   <= 1'b0;
        end
      end
      // else: de_stall -> hold pc, de_pc, de_instr, de_valid (front end frozen)
    end
  end

`ifdef RISCV_DEBUG
  // ==========================================================================
  // RISC-V DEBUG MODULE (in-core, DMI-register style) — minimal but real.
  //
  // Implements the three required primitives against 3-SIPP-EM's 3-stage pipeline:
  //   1) HALT   : haltreq (DMCONTROL bit31) halts the hart at the next clean
  //               instruction boundary. The held-but-not-yet-committed DE
  //               instruction's PC is saved to dpc; dcsr.cause is set (3=haltreq
  //               / 1=ebreak). An EBREAK executed while the DM is active also
  //               enters debug (cause=1). While halted the front end is frozen
  //               (dbg_freeze -> de_stall) so nothing fetches or retires.
  //   2) ABSTRACT GPR ACCESS : while halted, an Access-Register abstract command
  //               READS any GPR x1..x31 (from the shadow mirror, which tracks
  //               every architectural writeback) and WRITES any GPR (into both
  //               the shadow mirror and the real three_sipp_esr_regfile via the RF
  //               write port, muxed in below since no instruction is committing).
  //               dpc (regno 0x7b1) and dcsr (0x7b0) are also accessible.
  //   3) RESUME : resumereq (DMCONTROL bit30) restores dpc->PC and clears the
  //               halt, so execution continues from where it stopped with any
  //               debug-written register value in effect.
  //
  // DMI register map + abstract-command encoding are identical to the three_sipp_esr /
  // mist_es reference DMs, so the same DMI/arcmd helpers drive it.
  // ==========================================================================
  localparam [6:0] DM_DATA0     = 7'h04,
                   DM_DMCONTROL = 7'h10,
                   DM_DMSTATUS  = 7'h11,
                   DM_COMMAND   = 7'h17;

  logic        dbg_mode;        // hart is parked in debug mode
  logic        dbg_active;      // dmactive (DM enabled)
  logic        dbg_haltreq;     // sticky halt request from DMCONTROL[31]
  logic [31:0] dpc;             // debug PC (saved architectural PC at halt)
  logic [2:0]  dcsr_cause;      // dcsr.cause: 3=haltreq, 1=ebreak, 4=step
  logic [31:0] dm_data0;        // abstract command data register
  logic        dbg_pc_restore;  // pulse: main FSM must load dpc->PC (resume)

  // While in debug mode the pipeline is frozen. Exposed to de_stall above.
  // dbg_enter is folded in so the very instruction that TRIGGERS the halt is
  // held un-executed (its de_stall is asserted the same cycle) — dpc then points
  // at an instruction that has NOT retired, and resume re-runs it exactly once.
  wire dbg_freeze = dbg_mode || dbg_enter;
  assign dbg_halted = dbg_mode;

  // A clean instruction boundary in DE: the DE instruction would commit THIS
  // cycle (not mid multi-cycle op, not a fetch bubble). We halt just before it
  // commits, so it is held un-executed and dpc points at it.
  wire dbg_boundary = de_valid &&
                      !de_stall_nonmem && !mem_beat_stall && !amo_beat_stall;

  // EBREAK executed while the DM is active enters debug (opcode SYSTEM, imm=1,
  // funct3=0, rd=0, rs1=0). de_instr == 0x00100073.
  wire dbg_is_ebreak = de_valid && dbg_active && (de_instr == 32'h00100073);

  // Enter-debug this cycle (only when not already halted, at a boundary).
  wire dbg_enter = dbg_active && !dbg_mode && dbg_boundary &&
                   (dbg_haltreq || dbg_is_ebreak);

  // ---- abstract command decode (Access Register, aarsize=32) ----------------
  // arcmd word: bit16=write, bits[15:0]=regno. GPRs are 0x1000+n; dpc=0x7b1,
  // dcsr=0x7b0. cmdtype (bits[23:20]) is 0 for Access Register.
  wire        ac_write  = dbg_wdata[16];
  wire [15:0] ac_regno  = dbg_wdata[15:0];
  wire        ac_is_gpr = (ac_regno[15:5] == 11'h080);   // 0x1000..0x101f
  wire [4:0]  ac_gpr    = ac_regno[4:0];
  wire        ac_is_dpc = (ac_regno == 16'h07b1);
  wire        ac_is_dcsr= (ac_regno == 16'h07b0);

  // ---- DMI READ data (combinational) ----------------------------------------
  // DATA0 holds the last abstract read result / write source. DMSTATUS bit9 =
  // allhalted, bit11 = allrunning. DMCONTROL echoes haltreq/resumereq/dmactive.
  always_comb begin
    dbg_rdata = 32'd0;
    unique case (dbg_addr)
      DM_DATA0    : dbg_rdata = dm_data0;
      DM_DMCONTROL: dbg_rdata = {dbg_haltreq, 1'b0, 29'd0, dbg_active};
      DM_DMSTATUS : dbg_rdata = {20'd0, ~dbg_mode, dbg_mode, 10'd0} |
                                (dbg_mode ? 32'h0000_0200 : 32'h0000_0800);
      default     : dbg_rdata = 32'd0;
    endcase
  end
  // (dmstatus: bit9 allhalted = dbg_mode, bit11 allrunning = ~dbg_mode.)

  // Abstract GPR read value from the shadow mirror (tracks every writeback).
  wire [31:0] ac_gpr_val = (ac_gpr == 5'd0) ? 32'd0 : shadow_regs[ac_gpr];

  // Debug-driven RF write (only while halted, on a GPR write abstract command).
  logic        dbg_rf_we;
  logic [4:0]  dbg_rf_wa;
  logic [31:0] dbg_rf_wd;

  always_ff @(posedge clk) begin
    if (rst) begin
      dbg_mode    <= 1'b0;
      dbg_active  <= 1'b0;
      dbg_haltreq <= 1'b0;
      dpc         <= 32'd0;
      dcsr_cause  <= 3'd0;
      dm_data0    <= 32'd0;
      dbg_rf_we   <= 1'b0;
      dbg_rf_wa   <= 5'd0;
      dbg_rf_wd   <= 32'd0;
      dbg_pc_restore <= 1'b0;
    end else begin
      dbg_rf_we      <= 1'b0;       // default: no debug RF write this cycle
      dbg_pc_restore <= 1'b0;       // default: one-cycle pulse

      // ---- DMI register writes ----
      if (dbg_req && dbg_write) begin
        unique case (dbg_addr)
          DM_DATA0    : dm_data0 <= dbg_wdata;
          DM_DMCONTROL: begin
            dbg_active  <= dbg_wdata[0];             // dmactive
            dbg_haltreq <= dbg_wdata[31];            // haltreq (sticky)
            if (dbg_wdata[30] && dbg_mode) begin     // resumereq -> resume
              dbg_mode <= 1'b0;
              dbg_pc_restore <= 1'b1;                // signal PC restore to main FSM
            end
          end
          DM_COMMAND  : if (dbg_mode) begin
            // Access-Register abstract command executes immediately (halted).
            if (ac_write) begin
              // WRITE: source is dm_data0.
              if (ac_is_gpr && (ac_gpr != 5'd0)) begin
                dbg_rf_we <= 1'b1;                    // commit to real RF
                dbg_rf_wa <= ac_gpr;
                dbg_rf_wd <= dm_data0;
                shadow_regs[ac_gpr] <= dm_data0;     // keep mirror consistent
              end else if (ac_is_dpc) begin
                dpc <= dm_data0;
              end else if (ac_is_dcsr) begin
                dcsr_cause <= dm_data0[8:6];
              end
            end else begin
              // READ: latch the source into DATA0 for the controller to shift.
              if (ac_is_gpr)       dm_data0 <= ac_gpr_val;
              else if (ac_is_dpc)  dm_data0 <= dpc;
              else if (ac_is_dcsr) dm_data0 <= {23'd0, dcsr_cause, 6'd0}; // cause in [8:6]
            end
          end
          default: ;
        endcase
      end

      // ---- HALT ENTRY: save dpc + cause, park the hart ----
      if (dbg_enter) begin
        dbg_mode   <= 1'b1;
        dpc        <= de_pc;                          // PC of the held instr
        dcsr_cause <= dbg_is_ebreak ? 3'd1 : 3'd3;    // 1=ebreak, 3=haltreq
      end
    end
  end

  // dcsr read-back: assemble the standard-ish dcsr with cause in bits[8:6].
  // (Overrides the simplistic latch above at the DMI read mux; kept minimal.)
  // NOTE: the READ path writes dm_data0 with the cause already positioned.
`endif

`ifdef RISCV_FORMAL
  // ==========================================================================
  // RVFI retirement port — single channel driven from the WB stage.
  // 3-SIPP-EM retires at most one instruction per cycle (in-order 3-stage), so a
  // single channel is exact: every asserted rvfi_valid is one committed instr.
  // ==========================================================================
  assign rvfi_valid     = wb_valid;
  assign rvfi_order     = rvfi_order_r;
  assign rvfi_insn      = wb_instr;
  assign rvfi_trap      = wb_trap;           // illegal instruction / ECALL / EBREAK
  assign rvfi_halt      = 1'b0;
  assign rvfi_intr      = 1'b0;              // no interrupts modelled
  assign rvfi_mode      = 2'b11;             // M-mode
  assign rvfi_ixl       = 2'b01;             // XLEN=32
  assign rvfi_rs1_addr  = wb_rvfi_rs1;
  assign rvfi_rs2_addr  = wb_rvfi_rs2;
  assign rvfi_rs1_rdata = wb_rvfi_rs1v;
  assign rvfi_rs2_rdata = wb_rvfi_rs2v;
  // x0 never carries a write; report addr 0 / wdata 0 when rd is not written.
  assign rvfi_rd_addr   = (wb_rd_we && (wb_rd != 5'd0)) ? wb_rd  : 5'd0;
  assign rvfi_rd_wdata  = (wb_rd_we && (wb_rd != 5'd0)) ? wb_val : 32'd0;
  assign rvfi_pc_rdata  = wb_pc;
  assign rvfi_pc_wdata  = wb_pc_wdata;
  assign rvfi_mem_addr  = wb_rvfi_maddr;
  assign rvfi_mem_rmask = wb_rvfi_rmask;
  assign rvfi_mem_wmask = wb_rvfi_wmask;
  assign rvfi_mem_rdata = wb_rvfi_mrdata;
  assign rvfi_mem_wdata = wb_rvfi_mwdata;
`endif
endmodule
