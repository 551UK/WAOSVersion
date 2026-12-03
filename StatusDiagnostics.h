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
