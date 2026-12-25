#ifndef IS_FISHHOOK_H
#define IS_FISHHOOK_H
#include <stddef.h>

struct ISRebinding {
    const char *name;
    void *replacement;
    void **replaced;
};

// Rebinds imported C symbols in all currently loaded images and in images
// loaded later. Returns 0 on success.
int ISRebindSymbols(struct ISRebinding *rebindings, size_t count);
#endif
