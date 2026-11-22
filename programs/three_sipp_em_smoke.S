# three_sipp_em_smoke.S — self-check for the DISTINCT 3-SIPP-EM RV32IM core and its
# in-pipeline fused dot-product specialty (PDOT / PDOTA, custom-0 opcode 0x0B).
#
# Every check branches to `fail` (tohost=2) on mismatch; only if ALL checks
# pass do we store tohost=1 (PASS). Checks, in order:
#
#   A. Base RV32I ALU sanity: add, sub, and, or, sll.
#   B. M-extension: mul, div, rem (multi-cycle interlock in three_sipp_em_core).
#   C. Control flow: not-taken and taken branch.
#   D. Load/store round-trip through DRAM (0x8000_0000).
#   E. SPECIALTY — fused signed dot-product executed in the EXECUTE datapath:
#      Encoding (custom-0):  .insn r 0x0B, funct3, funct7=0, rd, rs1, rs2
#        funct3=0  PDOT  rd = sum_{i=0..3} sbyte(rs1)_i * sbyte(rs2)_i
#        funct3=1  PDOTA rd = rd_old + sum_{i=0..3} sbyte(rs1)_i * sbyte(rs2)_i
#      Lanes are the four signed 8-bit bytes of each source (lane0 = bits[7:0]).
#
#      E1. PDOT  rs1=0x04030201 ([1,2,3,4]) . rs2=0x08070605 ([5,6,7,8])
#            = 1*5 + 2*6 + 3*7 + 4*8 = 5+12+21+32 = 70          (hand-computed)
#      E2. PDOT  rs1=0xFFFFFFFF ([-1,-1,-1,-1]) . rs2=0x01010101 ([1,1,1,1])
#            = 4 * (-1) = -4 = 0xFFFFFFFC  (signed lane path)   (hand-computed)
#      E3. PDOTA rd_old=100, rs1=0x02020202 ([2,2,2,2]) . rs2=0x03030303 ([3,..])
#            = 100 + 4*(2*3) = 100 + 24 = 124                   (hand-computed)
#
    .section .text.init, "ax"
    .globl _start
_start:
    li   sp, 0x80008000

    # ======================================================================
    # A. Base RV32I ALU self-check
    # ======================================================================
    li   a1, 7
    li   a2, 6
    add  a3, a1, a2              # 7 + 6 = 13
    li   a4, 13
    bne  a3, a4, fail

    li   a5, 100
    li   a6, 58
    sub  a3, a5, a6             # 100 - 58 = 42
    li   a4, 42
    bne  a3, a4, fail

    li   a5, 0xF0F0
    li   a6, 0x0FF0
    and  a3, a5, a6             # 0x00F0
    li   a4, 0x00F0
    bne  a3, a4, fail

    li   a5, 0xF000
    li   a6, 0x000F
    or   a3, a5, a6             # 0xF00F
    li   a4, 0xF00F
    bne  a3, a4, fail

    li   a5, 1
    li   a6, 5
    sll  a3, a5, a6             # 1 << 5 = 32
    li   a4, 32
    bne  a3, a4, fail

    # ======================================================================
    # B. M-extension (multi-cycle interlock in three_sipp_em_core)
    # ======================================================================
    li   a1, 7
    li   a2, 6
    mul  a3, a1, a2             # 42
    li   a4, 42
    bne  a3, a4, fail

    li   a1, 100
    li   a2, 7
    div  a3, a1, a2             # 100/7 = 14
    li   a4, 14
    bne  a3, a4, fail
    rem  a3, a1, a2             # 100%7 = 2
    li   a4, 2
    bne  a3, a4, fail

    # ======================================================================
    # C. Control flow: not-taken and taken branch
    # ======================================================================
    li   a1, 5
    li   a2, 5
    bne  a1, a2, fail           # must NOT branch
    li   a2, 6
    bne  a1, a2, b_taken_ok     # must branch
    j    fail
b_taken_ok:

    # ======================================================================
    # D. Load/store round-trip through DRAM
    # ======================================================================
    li   s0, 0x80000000
    li   s1, 0xDEADBEEF
    sw   s1, 0(s0)
    li   s2, 0x0000CAFE
    sw   s2, 4(s0)
    lw   s3, 0(s0)
    bne  s3, s1, fail           # 0xDEADBEEF
    lw   s4, 4(s0)
    bne  s4, s2, fail           # 0x0000CAFE

    # ======================================================================
    # E1. PDOT positive lanes  [1,2,3,4].[5,6,7,8] = 70
    # ======================================================================
    li   a1, 0x04030201
    li   a2, 0x08070605
    .insn r 0x0B, 0, 0, a3, a1, a2      # PDOT a3, a1, a2
    li   a4, 70
    bne  a3, a4, fail

    # ======================================================================
    # E2. PDOT signed lanes    [-1,-1,-1,-1].[1,1,1,1] = -4
    # ======================================================================
    li   a1, 0xFFFFFFFF
    li   a2, 0x01010101
    .insn r 0x0B, 0, 0, a3, a1, a2      # PDOT a3, a1, a2
    li   a4, -4
    bne  a3, a4, fail

    # ======================================================================
    # E3. PDOTA multiply-accumulate  100 + [2,2,2,2].[3,3,3,3] = 124
    # ======================================================================
    li   a3, 100                        # rd_old = 100
    li   a1, 0x02020202
    li   a2, 0x03030303
    .insn r 0x0B, 1, 0, a3, a1, a2      # PDOTA a3, a1, a2 -> 100 + 24 = 124
    li   a4, 124
    bne  a3, a4, fail

    # ======================================================================
    # E4. EDGE — signed saturation-limit lanes: most-negative byte squared.
    #     [-128,-128,-128,-128].[-128,-128,-128,-128]
    #       each lane = (-128)*(-128) = 16384; sum = 4*16384 = 65536 = 0x10000.
    #     Exercises the full signed 8x8 product width and that partial products
    #     carry past bit 15 into the 32-bit reduction (would break if products
    #     were kept in 16 bits or saturated).                 (hand-computed)
    # ======================================================================
    li   a1, 0x80808080
    li   a2, 0x80808080
    .insn r 0x0B, 0, 0, a3, a1, a2      # PDOT a3, a1, a2
    li   a4, 0x00010000                 # 65536
    bne  a3, a4, fail

    # ======================================================================
    # E5. EDGE — empty lane mask / zero-length: every lane of rs2 is zero.
    #     [127,127,127,127].[0,0,0,0] = 0 . Reduction of an all-zero product
    #     vector must yield exactly 0 (no spurious accumulation).  (hand-computed)
    # ======================================================================
    li   a1, 0x7F7F7F7F
    li   a2, 0x00000000
    .insn r 0x0B, 0, 0, a3, a1, a2      # PDOT a3, a1, a2
    li   a4, 0
    bne  a3, a4, fail

    # ======================================================================
    # E6. EDGE — signed mixed-lane cancellation (checksum-style carry test):
    #     rs1 = 0x01FF01FF -> lanes [-1, +1, -1, +1]; rs2 = 0x02020202 [2,2,2,2]
    #       products [-2,+2,-2,+2] must cancel in the adder tree -> 0.
    #     Verifies sign-extension of negative partials is correct (a broken
    #     sign path would leave a large positive residue).       (hand-computed)
    # ======================================================================
    li   a1, 0x01FF01FF
    li   a2, 0x02020202
    .insn r 0x0B, 0, 0, a3, a1, a2      # PDOT a3, a1, a2
    li   a4, 0
    bne  a3, a4, fail

    # ======================================================================
    # E7. EDGE — PDOTA accumulate across a sign boundary:
    #     rd_old = -100 (0xFFFFFF9C); [127,127,127,127].[1,1,1,1] = 508.
    #       result = -100 + 508 = 408 = 0x00000198 . Confirms the MAC adds the
    #       signed prior rd and carries from a negative base to a positive
    #       result correctly.                                     (hand-computed)
    # ======================================================================
    li   a3, -100                       # rd_old = -100
    li   a1, 0x7F7F7F7F
    li   a2, 0x01010101
    .insn r 0x0B, 1, 0, a3, a1, a2      # PDOTA a3, a1, a2
    li   a4, 408
    bne  a3, a4, fail

    # ======================================================================
    # F. WIDENED int16 2-lane fused dot product (16x16 multiplier path).
    #    Encoding (custom-0):  .insn r 0x0B, funct3, funct7=0, rd, rs1, rs2
    #      funct3=2  PDOT16  rd = s16(rs1_lo)*s16(rs2_lo) + s16(rs1_hi)*s16(rs2_hi)
    #      funct3=3  PDOT16A rd = rd_old + [ int16 dot as above ]
    #    Lanes are the two signed 16-bit halfwords (lane0 = bits[15:0]).
    #
    #  F1. PDOT16 positive lanes  rs1=0x0003_0002 ([+2,+3]) . rs2=0x0005_0004 ([+4,+5])
    #        = 2*4 + 3*5 = 8 + 15 = 23                              (hand-computed)
    # ======================================================================
    li   a1, 0x00030002                 # hi=3, lo=2
    li   a2, 0x00050004                 # hi=5, lo=4
    .insn r 0x0B, 2, 0, a3, a1, a2      # PDOT16 a3, a1, a2
    li   a4, 23
    bne  a3, a4, fail

    #  F2. PDOT16 signed lanes  rs1=0xFFFF_0064 ([+100,-1]) . rs2=0x0002_FFFB ([-5,+2])
    #        lane0 = 100 * (-5)  = -500
    #        lane1 = (-1) * 2    = -2
    #        sum   = -502 = 0xFFFFFE0A                              (hand-computed)
    #      Negative-control note: if the 16-bit lanes were treated as UNSIGNED, lane0
    #      would be 100*0xFFFB = 100*65531 = 6553100 and the sum would NOT be -502;
    #      the -502 result therefore proves the signed 16x16 path.
    # ======================================================================
    li   a1, 0xFFFF0064                 # hi=-1, lo=+100
    li   a2, 0x0002FFFB                 # hi=+2, lo=-5
    .insn r 0x0B, 2, 0, a3, a1, a2      # PDOT16 a3, a1, a2
    li   a4, -502                       # 0xFFFFFE0A
    bne  a3, a4, fail

    #  F3. PDOT16 wide-magnitude lanes (product exceeds 16 bits, tests 32-bit width)
    #        rs1=0x7FFF_7FFF ([+32767,+32767]) . rs2=0x0002_0002 ([+2,+2])
    #        = 32767*2 + 32767*2 = 65534 + 65534 = 131068 = 0x0001FFFC (hand-computed)
    # ======================================================================
    li   a1, 0x7FFF7FFF                 # both lanes = +32767
    li   a2, 0x00020002                 # both lanes = +2
    .insn r 0x0B, 2, 0, a3, a1, a2      # PDOT16 a3, a1, a2
    li   a4, 0x0001FFFC                 # 131068
    bne  a3, a4, fail

    #  F4. PDOT16A int16 multiply-accumulate across a sign boundary
    #        rd_old = -1000 (0xFFFFFC18); rs1=0x0003_0003 ([+3,+3]) . rs2=0x000A_000A ([+10,+10])
    #        int16 dot = 3*10 + 3*10 = 60 ;  result = -1000 + 60 = -940 = 0xFFFFFC54
    #                                                               (hand-computed)
    # ======================================================================
    li   a3, -1000                      # rd_old = -1000
    li   a1, 0x00030003                 # both lanes = +3
    li   a2, 0x000A000A                 # both lanes = +10
    .insn r 0x0B, 3, 0, a3, a1, a2      # PDOT16A a3, a1, a2 -> -1000 + 60 = -940
    li   a4, -940                       # 0xFFFFFC54
    bne  a3, a4, fail

    # ======================================================================
    # all checks passed
    # ======================================================================
    li   t0, 0x20000000
    li   t1, 1
    sw   t1, 0(t0)
1:  j    1b

fail:
    li   t0, 0x20000000
    li   t1, 2
    sw   t1, 0(t0)
2:  j    2b
