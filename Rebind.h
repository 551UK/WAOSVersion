#pragma once
#include <stddef.h>
struct wa_rebinding { const char *name; void *replacement; void **replaced; };
int wa_rebind_symbols(struct wa_rebinding rebindings[], size_t count);
