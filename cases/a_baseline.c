/* Case A: CLANGOVER kernel (ML-KEM poly_frommsg), CTGREP's motivating example.
 * Constant-time at source level; clang 18 on x86-64 introduces a
 * secret-dependent branch at -O1 and above (CTGREP paper, Fig. 1, Table 1). */
#include <stdint.h>
#define KYBER_N 256
#define KYBER_Q 3329

void poly_frommsg(int16_t r[KYBER_N], const uint8_t msg[KYBER_N / 8]) {
  for (unsigned i = 0; i < KYBER_N / 8; i++) {
    for (unsigned j = 0; j < 8; j++) {
      int16_t mask = -(int16_t)((msg[i] >> j) & 1);
      r[8 * i + j] = mask & ((KYBER_Q + 1) / 2);
    }
  }
}
