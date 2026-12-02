#pragma once
#include <stddef.h>
struct wa_rebinding { const char *name; void *replacement; void **replaced; };
int wa_rebind_symbols(struct wa_rebinding rebindings[], size_t count);
unsigned long wa_rebind_count(void);
unsigned long wa_rebind_failures(void);
