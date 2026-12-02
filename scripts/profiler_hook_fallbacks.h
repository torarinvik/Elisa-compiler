/* The profiler-hook fallbacks, the one copy of them.
 *
 * The std's arena calls elisa_profile_* on every allocation so a profiler can be linked in
 * without recompiling; when none is, these definitions satisfy the references and cost a
 * predictable branch. write_profiler_hook_fallbacks.sh prints them for every link of a
 * stage0-compiled program and for the runtime object, and pymodule_runtime_fallback.c
 * includes them for an extension whose runtime was built without them.
 *
 * The includer defines ELISA_WEAK and includes <stddef.h> and <stdint.h> first. */
ELISA_WEAK uint32_t elisa_profile_allocation_negotiate(uint32_t version) { (void)version; return 0; }
ELISA_WEAK uint32_t elisa_profile_region_layout_negotiate(uint32_t version) { (void)version; return 0; }
ELISA_WEAK void elisa_profile_region_layout_v1(uintptr_t arena, size_t region, uintptr_t header, uintptr_t data, size_t capacity) { (void)arena; (void)region; (void)header; (void)data; (void)capacity; }
ELISA_WEAK void elisa_profile_allocation_event_v1(uint32_t kind, uintptr_t address, size_t size, uintptr_t old_address, size_t old_size, uintptr_t arena, size_t region) {
  (void)kind; (void)address; (void)size; (void)old_address; (void)old_size; (void)arena; (void)region;
}
