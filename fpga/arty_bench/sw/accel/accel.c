/* int8 kernels with and without the custom instructions: same C file, same flags, same
   data, results compared element by element. The scalar versions are written the way a
   compiler likes them (transposed operand, no aliasing), not as a straw man. */
#include <stdint.h>
int dhr_printf(const char *f, ...); uint32_t read_mtime(void);
#define N 32
static int8_t A[N][N] __attribute__((aligned(4))), Bt[N][N] __attribute__((aligned(4))), B[N][N] __attribute__((aligned(4)));
static int32_t Cs[N][N], Cd[N][N], Ct[N][N];
#define OP3(f3, rd, a, b) __asm__ volatile(".insn r 0x0b, " #f3 ", 0, %0, %1, %2" : "+r"(rd) : "r"(a), "r"(b))

static __attribute__((noinline)) void mm_scalar(void) {
  for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) {
    const int8_t *restrict a = A[i], *restrict b = Bt[j]; int32_t s = 0;
    for (int k = 0; k < N; k++) s += a[k] * b[k];
    Cs[i][j] = s;
  }
}
static __attribute__((noinline)) void mm_pdota(void) {
  for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) {
    const uint32_t *restrict a = (const uint32_t *)A[i], *restrict b = (const uint32_t *)Bt[j]; int32_t s = 0;
    for (int k = 0; k < N / 4; k++) { uint32_t x = a[k], y = b[k]; OP3(1, s, x, y); }
    Cd[i][j] = s;
  }
}
static __attribute__((noinline)) void mm_tile(void) {   /* 4x4 tiles; columns of A gathered once */
  static uint32_t Ac[N / 4][N];
  for (int t = 0; t < N / 4; t++) for (int k = 0; k < N; k++)
    Ac[t][k] = (uint8_t)A[4*t][k] | (uint32_t)(uint8_t)A[4*t+1][k] << 8 | (uint32_t)(uint8_t)A[4*t+2][k] << 16 | (uint32_t)(uint8_t)A[4*t+3][k] << 24;
  for (int t = 0; t < N / 4; t++) for (int j = 0; j < N; j += 4) {
    __asm__ volatile(".insn r 0x0b, 6, 0, x0, x0, x0");
    for (int k = 0; k < N; k++) { uint32_t x = Ac[t][k], y = *(const uint32_t *)&B[k][j];
      __asm__ volatile(".insn r 0x0b, 4, 0, x0, %0, %1" :: "r"(x), "r"(y)); }
    for (int i = 0; i < 4; i++) for (int c = 0; c < 4; c++) { int32_t r; uint32_t ix = 4*i + c;
      __asm__ volatile(".insn r 0x0b, 5, 0, %0, %1, x0" : "=r"(r) : "r"(ix)); Ct[4*t+i][j+c] = r; }
  }
}
int main(void) {
  uint32_t x = 12345, t0, t1, t2, t3; int bad = 0;
  for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) {
    x = x * 1103515245u + 12345u; A[i][j] = (int8_t)(x >> 16); x = x * 1103515245u + 12345u; B[i][j] = Bt[j][i] = (int8_t)(x >> 16); }
  t0 = read_mtime(); mm_scalar(); t1 = read_mtime(); mm_pdota(); t2 = read_mtime(); mm_tile(); t3 = read_mtime();
  uint32_t h = 0;
  for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) { bad += Cs[i][j] != Cd[i][j]; bad += Cs[i][j] != Ct[i][j]; h = h * 31 + (uint32_t)Cs[i][j]; }
  dhr_printf("int8 matrix multiply %dx%d, cycles\n", N, N);
  dhr_printf("  scalar RV32IM    : %d\n", (int)(t1 - t0));
  dhr_printf("  PDOTA            : %d\n", (int)(t2 - t1));
  dhr_printf("  POPA 4x4 tiles   : %d  (including packing A)\n", (int)(t3 - t2));
  dhr_printf("  result hash      : %d\n", (int)h);
  dhr_printf(bad ? "ACCEL: FAIL\n" : "ACCEL: PASS\n");
  return 0;
}
