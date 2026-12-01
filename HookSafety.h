#ifndef WA_HOOK_SAFETY_H
#define WA_HOOK_SAFETY_H
#include <stdint.h>
#include <stdbool.h>
#include <string.h>

// ARM64 immediate B instructions can be short branch veneers. Reject them
// conservatively instead of asking a hook engine to relocate a tiny thunk.
// Adapted from upstream MIT-licensed code; see THIRD_PARTY_LICENSES.
static inline bool WAARM64InstructionSupported(uint32_t insn) {
    return !((insn & 0xFC000000) == 0x14000000);
}
static inline bool WAHookTargetSupported(const void *target) {
    if (!target) return false;
#if defined(__aarch64__) || defined(__arm64__)
    if ((uintptr_t)target % sizeof(uint32_t)) return false;
    uint32_t insn;
    memcpy(&insn,target,sizeof(insn));
    return WAARM64InstructionSupported(insn);
#else
    return true;
#endif
}
#endif
