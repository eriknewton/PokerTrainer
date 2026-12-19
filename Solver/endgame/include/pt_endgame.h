// Endgame query library for Poker Trainer. Text contract: Solver/PROTOCOL.md (version 1).
#ifndef PT_ENDGAME_H
#define PT_ENDGAME_H
#include <stdint.h>

// Answers one request. `request` is NUL-terminated UTF-8 text. The response is written
// NUL-terminated into `out`, at most `capacity` bytes including the NUL.
// Returns the response length in bytes excluding the NUL. A return value of `capacity` or more
// means the response was cut short: call again with a buffer of at least the returned value plus one.
// Safe to call from any thread; calls are answered one at a time.
int32_t pt_endgame_query(const char *request, char *out, int32_t capacity);

// Requests cooperative cancellation of any currently running solve. Safe to call from any thread.
void pt_endgame_cancel(void);

#endif
