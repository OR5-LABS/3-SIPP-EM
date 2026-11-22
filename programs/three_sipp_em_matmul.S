# three_sipp_em_matmul.S — directed test for the 3-SIPP-EM MATRIX-TILE ENGINE.
#
# Computes a full 4x4 . 4x4 int8 -> int32 matrix multiply  C = A . B  using the
# new outer-product-accumulate instruction and the 4x4 int32 accumulator file,
# then reads out all 16 int32 result elements and checks each against a Python
# golden (see below). A mismatch on ANY element branches to `fail` (tohost=2);
# only if all 16 match do we store tohost=1 (PASS).
#
# Custom-0 (opcode 0x0B) tile-engine encodings (funct7=0):
#   funct3=4  POPA   rd,rs1,rs2 : for i,j ACC[i][j] += sbyte(rs1)_i*sbyte(rs2)_j
#                                 (rs1 = column A[:,k], rs2 = row B[k,:]; no rd)
#   funct3=5  ACCRD  rd,rs1     : rd = ACC[ rs1[3:0] ]  (linear index i*4+j)
#   funct3=6  ACCCLR            : zero all 16 accumulators (no rd)
#
# A tile multiply is: ACCCLR ; POPA(k=0..3) ; then 16x ACCRD to extract C.
#
# GOLDEN (numpy, hand-transcribed):
#   A = [[ 1, 2, 3, 4],[ 5,-6, 7,-8],[-9,10,-11,12],[13,14,15,16]]
#   B = [[ 2, 0,-1, 3],[ 1, 4,-2, 0],[  5,-3,  1, 2],[-4, 2, 6,-1]]
#   C = A.B =
#     [   3,   7,  22,   5]
#     [  71, -61, -34,  37]
#     [-111,  97,  50, -61]
#     [  51,  43,  70,  53]
#
# POPA operands (little-endian lane packing, lane0 = bits[7:0]):
#   colA[:,0]=[1,5,-9,13]  ->0x0DF70501    rowB[0,:]=[2,0,-1,3] ->0x03FF0002
#   colA[:,1]=[2,-6,10,14] ->0x0E0AFA02    rowB[1,:]=[1,4,-2,0] ->0x00FE0401
#   colA[:,2]=[3,7,-11,15] ->0x0FF50703    rowB[2,:]=[5,-3,1,2] ->0x0201FD05
#   colA[:,3]=[4,-8,12,16] ->0x100CF804    rowB[3,:]=[-4,2,6,-1]->0xFF0602FC
#
    .section .text.init, "ax"
    .globl _start
_start:
    li   sp, 0x80008000

    # ----------------------------------------------------------------------
    # 1. Clear the accumulator file.
    # ----------------------------------------------------------------------
    .insn r 0x0B, 6, 0, x0, x0, x0      # ACCCLR

    # Sanity: after ACCCLR, every element reads 0.
    li   a1, 0
    .insn r 0x0B, 5, 0, a3, a1, x0      # ACCRD a3 = ACC[0]
    bne  a3, x0, fail
    li   a1, 15
    .insn r 0x0B, 5, 0, a3, a1, x0      # ACCRD a3 = ACC[15]
    bne  a3, x0, fail

    # ----------------------------------------------------------------------
    # 2. Four rank-1 outer-product accumulations: C = sum_k A[:,k] (x) B[k,:]
    # ----------------------------------------------------------------------
    li   a1, 0x0DF70501                 # colA[:,0]
    li   a2, 0x03FF0002                 # rowB[0,:]
    .insn r 0x0B, 4, 0, x0, a1, a2      # POPA k=0

    li   a1, 0x0E0AFA02                 # colA[:,1]
    li   a2, 0x00FE0401                 # rowB[1,:]
    .insn r 0x0B, 4, 0, x0, a1, a2      # POPA k=1

    li   a1, 0x0FF50703                 # colA[:,2]
    li   a2, 0x0201FD05                 # rowB[2,:]
    .insn r 0x0B, 4, 0, x0, a1, a2      # POPA k=2

    li   a1, 0x100CF804                 # colA[:,3]
    li   a2, 0xFF0602FC                 # rowB[3,:]
    .insn r 0x0B, 4, 0, x0, a1, a2      # POPA k=3

    # ----------------------------------------------------------------------
    # 3. Read out all 16 int32 accumulators and check against the golden.
    #    Helper pattern per element: load index into a1, ACCRD into a3,
    #    load golden into a4, bne fail.
    # ----------------------------------------------------------------------
    # row 0 : 3, 7, 22, 5
    li a1,0;  .insn r 0x0B,5,0,a3,a1,x0;  li a4,3;    bne a3,a4,fail
    li a1,1;  .insn r 0x0B,5,0,a3,a1,x0;  li a4,7;    bne a3,a4,fail
    li a1,2;  .insn r 0x0B,5,0,a3,a1,x0;  li a4,22;   bne a3,a4,fail
    li a1,3;  .insn r 0x0B,5,0,a3,a1,x0;  li a4,5;    bne a3,a4,fail
    # row 1 : 71, -61, -34, 37
    li a1,4;  .insn r 0x0B,5,0,a3,a1,x0;  li a4,71;   bne a3,a4,fail
    li a1,5;  .insn r 0x0B,5,0,a3,a1,x0;  li a4,-61;  bne a3,a4,fail
    li a1,6;  .insn r 0x0B,5,0,a3,a1,x0;  li a4,-34;  bne a3,a4,fail
    li a1,7;  .insn r 0x0B,5,0,a3,a1,x0;  li a4,37;   bne a3,a4,fail
    # row 2 : -111, 97, 50, -61
    li a1,8;  .insn r 0x0B,5,0,a3,a1,x0;  li a4,-111; bne a3,a4,fail
    li a1,9;  .insn r 0x0B,5,0,a3,a1,x0;  li a4,97;   bne a3,a4,fail
    li a1,10; .insn r 0x0B,5,0,a3,a1,x0;  li a4,50;   bne a3,a4,fail
    li a1,11; .insn r 0x0B,5,0,a3,a1,x0;  li a4,-61;  bne a3,a4,fail
    # row 3 : 51, 43, 70, 53
    li a1,12; .insn r 0x0B,5,0,a3,a1,x0;  li a4,51;   bne a3,a4,fail
    li a1,13; .insn r 0x0B,5,0,a3,a1,x0;  li a4,43;   bne a3,a4,fail
    li a1,14; .insn r 0x0B,5,0,a3,a1,x0;  li a4,70;   bne a3,a4,fail
    li a1,15; .insn r 0x0B,5,0,a3,a1,x0;  li a4,53;   bne a3,a4,fail

    # ----------------------------------------------------------------------
    # 4. NEGATIVE-CONTROL element (element index 5, golden C[1][1] = -61).
    #    When +NEG (built with -DNEG) the expected value is corrupted to -60,
    #    so this bne MUST take -> FAIL. Without NEG the true golden is used and
    #    this check passes. This proves the read-out/golden check is load-bearing.
    # ----------------------------------------------------------------------
    li   a1, 5
    .insn r 0x0B, 5, 0, a3, a1, x0      # ACCRD a3 = ACC[5] = -61
#ifdef NEG
    li   a4, -60                        # CORRUPTED expected -> must FAIL
#else
    li   a4, -61                        # true golden
#endif
    bne  a3, a4, fail

    # ----------------------------------------------------------------------
    # all 16 elements matched
    # ----------------------------------------------------------------------
    li   t0, 0x20000000
    li   t1, 1
    sw   t1, 0(t0)
1:  j    1b

fail:
    li   t0, 0x20000000
    li   t1, 2
    sw   t1, 0(t0)
2:  j    2b
