// Stand-in for the endgame library on the iOS Simulator, used only when the Rust simulator target
// is not installed (see build-xcframework.sh). It answers every request with the protocol's error
// response, so in the simulator the Strong opponent plays its ordinary rules and the app still
// builds and runs. It never pretends to calculate anything.
// Must match pt_endgame_query in ../include/pt_endgame.h and the error form in ../../PROTOCOL.md.
#include <stdint.h>
#include <string.h>

int32_t pt_endgame_query(const char *request, char *out, int32_t capacity) {
    (void)request;
    static const char answer[] = "version=1\nstatus=error\nerror=not built for the simulator\n";
    const int32_t length = (int32_t)(sizeof answer - 1);
    if (out && capacity > 0) {
        const int32_t count = length < capacity - 1 ? length : capacity - 1;
        memcpy(out, answer, (size_t)count);
        out[count] = 0;
    }
    return length;
}

void pt_endgame_cancel(void) {}
