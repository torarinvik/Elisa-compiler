/* The C side of odd_addresses.elisa. On x86-64 its two functions start at an odd address,
   whatever the C compiler's options: a byte stands between the alignment and the label. */
#include <stdint.h>

#if defined(__x86_64__)
#define TEXT_OF(name) #name
#define SYMBOL(prefix, name) TEXT_OF(prefix) name
#define SYMBOL_OF(prefix, name) SYMBOL(prefix, name)
#define ODD_FUNCTION(name, body)                                             \
  __asm__(".text\n.p2align 4\n.byte 0xcc\n"                                  \
          ".globl " SYMBOL_OF(__USER_LABEL_PREFIX__, name) "\n"              \
          SYMBOL_OF(__USER_LABEL_PREFIX__, name) ":\n" body "\nret\n")
int c_odd_add_one(int value);
int c_odd_triple(int value);
ODD_FUNCTION("c_odd_add_one", "leal 1(%rdi), %eax");
ODD_FUNCTION("c_odd_triple", "leal (%rdi,%rdi,2), %eax");
static const uintptr_t expected_lowest_bit = 1;
#else
int c_odd_add_one(int value) { return value + 1; }
int c_odd_triple(int value) { return value * 3; }
static const uintptr_t expected_lowest_bit = 0;
#endif

typedef int (*action)(int);
struct table { int64_t before; action chosen; };

/* The exported Elisa function that calls what C gives it. */
int elisa_apply(action given, int value);

static action kept;

int c_places_as_expected(void) {
  volatile uintptr_t first = (uintptr_t)c_odd_add_one, second = (uintptr_t)c_odd_triple;
  return (first & 1) == expected_lowest_bit && (second & 1) == expected_lowest_bit;
}
action c_choose(int which) { return which == 0 ? c_odd_add_one : c_odd_triple; }
void c_fill(struct table *table, int which) { table->chosen = c_choose(which); }
void c_keep(action given) { kept = given; }
action c_kept(void) { return kept; }
int c_applies_in_elisa(int value) { return elisa_apply(c_odd_triple, elisa_apply(c_odd_add_one, value)); }
