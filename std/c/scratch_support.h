#ifndef MT_SCRATCH_SUPPORT_H
#define MT_SCRATCH_SUPPORT_H

#include <stdint.h>

#ifndef MT_SCRATCH_LINKAGE
#define MT_SCRATCH_LINKAGE
#endif

MT_SCRATCH_LINKAGE void* mt_scratch_alloc(uintptr_t size, uintptr_t alignment);
MT_SCRATCH_LINKAGE void mt_scratch_mark_state_v2(uintptr_t* block_index, uintptr_t* offset, uintptr_t* token);
MT_SCRATCH_LINKAGE void mt_scratch_reset_v2(uintptr_t block_index, uintptr_t offset, uintptr_t token);
MT_SCRATCH_LINKAGE void mt_scratch_release_all(void);
MT_SCRATCH_LINKAGE uintptr_t mt_scratch_used_bytes(void);
MT_SCRATCH_LINKAGE uintptr_t mt_scratch_reserved_bytes(void);

#endif
