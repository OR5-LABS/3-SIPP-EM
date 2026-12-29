// The custom-0 instructions of 3-SIPP-EM as a program, written from the instruction list in the
// header of the core. Used by the comparison with Spike, which executes everything else.
#pragma once
#include <cstdint>
struct EmRef {
  typedef uint32_t u32; typedef int64_t i64;
  u32 acc[16] = {0};
  struct Out { bool rd = false; u32 v = 0; };
  static i64 b(u32 x, int i) { return (int8_t)(x >> (8 * i)); }
  static i64 h(u32 x, int i) { return (int16_t)(x >> (16 * i)); }
  static bool custom(u32 i) { return (i & 0x7f) == 0x0b; }
  static bool legal(u32 i) { return custom(i) && (i >> 12 & 7) != 7; }     // funct7 is not decoded
  Out exec(u32 i, u32 x, u32 y, u32 old) {
    Out o; u32 f = i >> 12 & 7; i64 s = f == 1 || f == 3 ? old : 0;
    switch (f) {
    case 0: case 1: for (int k = 0; k < 4; k++) s += b(x, k) * b(y, k); o = {true, (u32)s}; break;
    case 2: case 3: for (int k = 0; k < 2; k++) s += h(x, k) * h(y, k); o = {true, (u32)s}; break;
    case 4: for (int r = 0; r < 4; r++) for (int c = 0; c < 4; c++) acc[4 * r + c] += (u32)(b(x, r) * b(y, c)); break;
    case 5: o = {true, acc[x & 15]}; break;
    case 6: for (u32 &a : acc) a = 0; break; }
    return o; }
};
