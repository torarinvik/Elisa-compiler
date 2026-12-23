/* What a resumable program needs from its host on wasm32: a C allocator with a 32-bit
   size_t, the byte helpers and the process functions of the native runtime object.
   A block is freed once and only at the address malloc returned, so a frame that is
   released to the wrong place stops the program. */
#include <stddef.h>
#include <stdint.h>

#define PAGE_BYTES 65536u
#define LIVE 0x4c495645u

/* 16 bytes, so that the block behind it has the alignment malloc promises. */
typedef struct block {
  _Alignas(16) uint32_t state;
  uint32_t class;
  struct block *next;
} block;

extern unsigned char __heap_base;
static uintptr_t unused;
static block *released[32];

void *malloc(size_t size) {
  uint32_t class = 5;
  while (((size_t)1 << class) < size + sizeof(block)) class++;
  block *taken = released[class];
  if (taken) {
    released[class] = taken->next;
  } else {
    if (!unused) unused = ((uintptr_t)&__heap_base + 15) & ~(uintptr_t)15;
    taken = (block *)unused;
    unused += (size_t)1 << class;
    uintptr_t end = __builtin_wasm_memory_size(0) * PAGE_BYTES;
    if (unused > end && __builtin_wasm_memory_grow(0, (unused - end + PAGE_BYTES - 1) / PAGE_BYTES) == (size_t)-1)
      __builtin_trap();
  }
  taken->state = LIVE;
  taken->class = class;
  return taken + 1;
}

void free(void *address) {
  if (!address) return;
  block *freed = (block *)address - 1;
  if (freed->state != LIVE) __builtin_trap();
  freed->state = 0;
  freed->next = released[freed->class];
  released[freed->class] = freed;
}

void *memcpy(void *destination, const void *source, size_t count) {
  for (size_t index = 0; index < count; index++) ((unsigned char *)destination)[index] = ((const unsigned char *)source)[index];
  return destination;
}

void *memset(void *destination, int value, size_t count) {
  for (size_t index = 0; index < count; index++) ((unsigned char *)destination)[index] = (unsigned char)value;
  return destination;
}

void *calloc(size_t count, size_t size) {
  void *cleared = malloc(count * size);
  return memset(cleared, 0, count * size);
}

int memcmp(const void *left, const void *right, size_t count) {
  for (size_t index = 0; index < count; index++) {
    int difference = ((const unsigned char *)left)[index] - ((const unsigned char *)right)[index];
    if (difference) return difference;
  }
  return 0;
}

void abort(void) { __builtin_trap(); }

/* The low 128 bits of a product, which LLVM calls for to check a 64-bit multiplication. */
__int128 __multi3(__int128 left, __int128 right) {
  uint64_t left_low = (uint64_t)left, right_low = (uint64_t)right;
  uint64_t a = left_low >> 32, b = (uint32_t)left_low, c = right_low >> 32, d = (uint32_t)right_low;
  uint64_t low = b * d;
  uint64_t middle = a * d + (low >> 32);
  uint64_t other_middle = b * c + (uint32_t)middle;
  uint64_t high = a * c + (middle >> 32) + (other_middle >> 32);
  high += (uint64_t)((unsigned __int128)left >> 64) * right_low + left_low * (uint64_t)((unsigned __int128)right >> 64);
  return (__int128)((unsigned __int128)high << 64 | other_middle << 32 | (uint32_t)low);
}

/* A failed check reports itself through these before it aborts. The compiler declares the
   integers of the last two with 64 bits on every target. */
int printf(const char *format, ...) { (void)format; return 0; }
int64_t backtrace(void **frames, int64_t capacity) { (void)frames; (void)capacity; return 0; }
void backtrace_symbols_fd(void *const *frames, int64_t count, int64_t descriptor) { (void)frames; (void)count; (void)descriptor; }

/* No profiler: the runtime asks for a version and gets none. */
uint32_t elisa_profile_allocation_negotiate(uint32_t version) { (void)version; return 0; }
void elisa_profile_allocation_event_v1(uint32_t kind, uintptr_t address, size_t size, uintptr_t old_address, size_t old_size, uintptr_t arena, size_t region) {
  (void)kind; (void)address; (void)size; (void)old_address; (void)old_size; (void)arena; (void)region;
}
uint32_t elisa_profile_region_layout_negotiate(uint32_t version) { (void)version; return 0; }
void elisa_profile_region_layout_v1(uintptr_t arena, size_t region, uintptr_t header, uintptr_t base, size_t capacity) {
  (void)arena; (void)region; (void)header; (void)base; (void)capacity;
}
