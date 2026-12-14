#include <lean/lean.h>
#include <sys/mman.h>
#include <string.h>
#include <stdint.h>

/* asmjit's JitRuntime model, minimal: map a page RW, copy the emitted bytes,
   flip it to R+X (never W+X at once), call it as uint64_t(*)(void), free. */
uint64_t lean_asmjit_jit_call(lean_obj_arg code) {
  size_t n = lean_sarray_size(code);
  const uint8_t *p = lean_sarray_cptr(code);
  size_t pg = 4096, len = (n + pg - 1) & ~(pg - 1);
  void *mem = mmap(NULL, len, PROT_READ | PROT_WRITE,
                   MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (mem == MAP_FAILED) { lean_dec(code); return (uint64_t)-1; }
  memcpy(mem, p, n);
  if (mprotect(mem, len, PROT_READ | PROT_EXEC) != 0) { munmap(mem, len); lean_dec(code); return (uint64_t)-2; }
  __builtin___clear_cache((char *)mem, (char *)mem + n); /* needed on arm64/riscv64 */
  uint64_t (*fn)(void) = (uint64_t (*)(void))mem;
  uint64_t r = fn();
  munmap(mem, len);
  lean_dec(code);
  return r;
}
