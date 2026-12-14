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

/* JIT convention: rdi = pointer to a u64 argv built from `argv` (one per param, 0 at buffer
   slots) with each buffer pointer written at bufPos[j]. Buffers mutate in place. */
#include <stdlib.h>
uint64_t lean_anvil_jit_run(lean_obj_arg code, lean_obj_arg argvA, lean_obj_arg bufs, lean_obj_arg bufPos) {
  size_t n = lean_sarray_size(code);
  const uint8_t *p = lean_sarray_cptr(code);
  size_t pg = 4096, len = (n + pg - 1) & ~(pg - 1);
  void *mem = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (mem == MAP_FAILED) { lean_dec(code); lean_dec(argvA); lean_dec(bufs); lean_dec(bufPos); return (uint64_t)-1; }
  memcpy(mem, p, n);
  mprotect(mem, len, PROT_READ | PROT_EXEC);
  __builtin___clear_cache((char *)mem, (char *)mem + n);
  size_t np = lean_array_size(argvA);
  uint64_t *argv = (uint64_t *)calloc(np ? np : 1, sizeof(uint64_t));
  for (size_t i = 0; i < np; i++) argv[i] = (uint64_t)lean_unbox_uint32(lean_array_get_core(argvA, i));
  size_t nb = lean_array_size(bufs);
  for (size_t j = 0; j < nb; j++) {
    size_t pos = (size_t)lean_unbox_uint32(lean_array_get_core(bufPos, j));
    if (pos < np) argv[pos] = (uint64_t)(uintptr_t)lean_sarray_cptr(lean_array_get_core(bufs, j));
  }
  uint64_t (*fn)(uint64_t *) = (void *)mem;
  uint64_t r = fn(argv);
  free(argv); munmap(mem, len);
  lean_dec(code); lean_dec(argvA); lean_dec(bufs); lean_dec(bufPos);
  return r;
}
