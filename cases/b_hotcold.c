/* Case B: identical kernel, placed on a path that LLVM's HotColdSplitting
 * pass considers cold (it calls a function marked cold). With
 * -mllvm -hot-cold-split=true, the region is extracted into a new function
 * "<caller>.cold.N" during the middle-end, i.e. after CTGREP records IR. */
#include <stdint.h>
#define KYBER_N 256
#define KYBER_Q 3329

__attribute__((cold, noinline)) void log_rare_event(void);

void decode_msg(int16_t r[KYBER_N], const uint8_t msg[KYBER_N / 8], int rare) {
  if (rare) {
    log_rare_event();
    for (unsigned i = 0; i < KYBER_N / 8; i++) {
      for (unsigned j = 0; j < 8; j++) {
        int16_t mask = -(int16_t)((msg[i] >> j) & 1);
        r[8 * i + j] = mask & ((KYBER_Q + 1) / 2);
      }
    }
  }
}
