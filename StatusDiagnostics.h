#pragma once
#include <stdbool.h>
#include <stdatomic.h>
// Process-local flags only. No allocation or I/O in the callbacks.
enum WADiagIndex { WADiagVersion, WADiagBuild, WADiagProcess, WADiagNamed, WADiagCount };
enum WADiagState { WADiagPending, WADiagOff, WADiagNoClass, WADiagProperty, WADiagSetter, WADiagGetter, WADiagInstalled, WADiagRegistered, WADiagUnavailable };
static bool waDiagEnabled;
static _Thread_local bool waDiagWriting;
static _Atomic unsigned waDiagState[WADiagCount];
static _Atomic bool waDiagCalled[WADiagCount];
static inline void WADiagSet(unsigned index, unsigned state) {
    if (waDiagEnabled) atomic_store_explicit(&waDiagState[index],state,memory_order_relaxed);
}
static inline void WADiagSeen(unsigned index) {
    if (waDiagEnabled && !waDiagWriting) atomic_store_explicit(&waDiagCalled[index],true,memory_order_relaxed);
}

// Read-only startup installation observations, separate from hook execution.
enum WAExpiryInstallState { WAExpiryUnchecked, WAExpiryClassMissing, WAExpiryMethodMissing,
    WAExpirySignatureMismatch, WAExpiryInstalled, WAExpiryNotVerified, WAExpiryUnavailable, WAExpiryRequested };
enum { WAExpiryInstallCount = 8 };
static _Atomic unsigned waExpiryInstallState[WAExpiryInstallCount];
static inline void WAExpiryDiagSet(unsigned index, unsigned state) {
    if (waDiagEnabled && index<WAExpiryInstallCount)
        atomic_store_explicit(&waExpiryInstallState[index],state,memory_order_relaxed);
}

