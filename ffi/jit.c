#include <lean/lean.h>
#include <sys/mman.h>
#include <string.h>
#include <stdint.h>

/* asmjit's JitRuntime model, minimal: map a page RW, copy the emitted bytes,
   flip it to R+X (never W+X at once), call it as uint64_t(*)(void), free. */
uint64_t lean_anvil_jit_call(lean_obj_arg code) {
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

/* Run with SysV integer args: scalars (Array UInt32) then buffer pointers (Array ByteArray),
   up to 6 total; buffers are mutated in place. */
uint64_t lean_anvil_jit_run(lean_obj_arg code, lean_obj_arg scalars, lean_obj_arg bufs) {
  size_t n = lean_sarray_size(code);
  const uint8_t *p = lean_sarray_cptr(code);
  size_t pg = 4096, len = (n + pg - 1) & ~(pg - 1);
  void *mem = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (mem == MAP_FAILED) { lean_dec(code); lean_dec(scalars); lean_dec(bufs); return (uint64_t)-1; }
  memcpy(mem, p, n);
  mprotect(mem, len, PROT_READ | PROT_EXEC);
  __builtin___clear_cache((char *)mem, (char *)mem + n);
  uint64_t a[6] = {0,0,0,0,0,0};
  size_t k = 0, ns = lean_array_size(scalars), nb = lean_array_size(bufs);
  for (size_t i = 0; i < ns && k < 6; i++) a[k++] = (uint64_t)lean_unbox_uint32(lean_array_get_core(scalars, i));
  for (size_t i = 0; i < nb && k < 6; i++) a[k++] = (uint64_t)(uintptr_t)lean_sarray_cptr(lean_array_get_core(bufs, i));
  uint64_t (*fn)(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t,uint64_t) = (void *)mem;
  uint64_t r = fn(a[0],a[1],a[2],a[3],a[4],a[5]);
  munmap(mem, len);
  lean_dec(code); lean_dec(scalars); lean_dec(bufs);
  return r;
}
