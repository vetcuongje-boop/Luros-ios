// Minimal Mach-O symbol rebinding (fishhook-style), 64-bit Apple platforms.
#import "Fishhook.h"
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

typedef struct mach_header_64 ISHeader;
typedef struct segment_command_64 ISSegment;
typedef struct section_64 ISSection;
typedef struct nlist_64 ISNList;

typedef struct ISRebindingNode {
    struct ISRebindingNode *next;
    struct ISRebinding *bindings; // heap-owned copy: callers pass stack arrays
    size_t count;
} ISRebindingNode;

static ISRebindingNode *gHead = NULL;
static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;

static void ISRebindSection(ISRebindingNode *node, ISSection *section,
                            intptr_t slide, ISNList *symtab, char *strtab,
                            uint32_t *indirect) {
    uint32_t *indexes = indirect + section->reserved1;
    void **bindings = (void **)((uintptr_t)slide + section->addr);
    for (uint32_t i = 0; i < section->size / sizeof(void *); i++) {
        uint32_t idx = indexes[i];
        if (idx == INDIRECT_SYMBOL_ABS || idx == INDIRECT_SYMBOL_LOCAL ||
            (idx & INDIRECT_SYMBOL_LOCAL)) {
            continue;
        }
        const char *name = strtab + symtab[idx].n_un.n_strx;
        if (name[0] == '\0' || name[1] == '\0') continue;
        for (ISRebindingNode *cur = node; cur; cur = cur->next) {
            for (size_t j = 0; j < cur->count; j++) {
                if (strcmp(name + 1, cur->bindings[j].name) == 0) {
                    if (cur->bindings[j].replaced) {
                        *cur->bindings[j].replaced = bindings[i];
                    }
                    bindings[i] = cur->bindings[j].replacement;
                    goto next_binding;
                }
            }
        }
    next_binding:;
    }
}

static void ISRebindImage(void *header, intptr_t slide) {
    if (!header || ((ISHeader *)header)->magic != MH_MAGIC_64) return;
    ISHeader *h = (ISHeader *)header;
    ISNList *symtab = NULL;
    char *strtab = NULL;
    uint32_t *indirect = NULL;
    const struct load_command *cmd = (const struct load_command *)((char *)h + sizeof(ISHeader));
    for (uint32_t i = 0; i < h->ncmds; i++) {
        if (cmd->cmd == LC_SYMTAB) {
            const struct symtab_command *s = (const struct symtab_command *)cmd;
            symtab = (ISNList *)((uintptr_t)slide + s->symoff);
            strtab = (char *)((uintptr_t)slide + s->stroff);
        } else if (cmd->cmd == LC_DYSYMTAB) {
            const struct dysymtab_command *d = (const struct dysymtab_command *)cmd;
            indirect = (uint32_t *)((uintptr_t)slide + d->indirectsymoff);
        }
        cmd = (const struct load_command *)((char *)cmd + cmd->cmdsize);
    }
    if (!symtab || !strtab || !indirect) return;
    pthread_mutex_lock(&gLock);
    ISRebindingNode *node = gHead;
    pthread_mutex_unlock(&gLock);
    if (!node) return;

    cmd = (const struct load_command *)((char *)h + sizeof(ISHeader));
    for (uint32_t i = 0; i < h->ncmds; i++) {
        if (cmd->cmd == LC_SEGMENT_64) {
            const ISSegment *seg = (const ISSegment *)cmd;
            const ISSection *secs = (const ISSection *)((char *)seg + sizeof(ISSegment));
            for (uint32_t j = 0; j < seg->nsects; j++) {
                const char *sect = secs[j].sectname;
                const char *segname = secs[j].segname;
                // Only __la_symbol_ptr: __got holds pointer-authenticated
                // values on arm64e and must not be written with raw pointers.
                (void)segname;
                int isStub = strcmp(sect, "__la_symbol_ptr") == 0;
                if (isStub) {
                    ISRebindSection(node, (ISSection *)&secs[j], slide,
                                    symtab, strtab, indirect);
                }
            }
        }
        cmd = (const struct load_command *)((char *)cmd + cmd->cmdsize);
    }
}

static void ISImageAdded(const struct mach_header *mh, intptr_t slide) {
    ISRebindImage((void *)mh, slide);
}

int ISRebindSymbols(struct ISRebinding *rebindings, size_t count) {
    ISRebindingNode *node = (ISRebindingNode *)calloc(1, sizeof(ISRebindingNode));
    if (!node) return -1;
    node->bindings = (struct ISRebinding *)calloc(count ? count : 1,
                                                  sizeof(struct ISRebinding));
    if (!node->bindings) {
        free(node);
        return -1;
    }
    memcpy(node->bindings, rebindings, count * sizeof(struct ISRebinding));
    node->count = count;
    pthread_mutex_lock(&gLock);
    node->next = gHead;
    gHead = node;
    pthread_mutex_unlock(&gLock);

    static int registered = 0;
    if (!registered) {
        _dyld_register_func_for_add_image(ISImageAdded);
        registered = 1;
    }
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n; i++) {
        ISRebindImage((void *)_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i));
    }
    return 0;
}
