# lean-anvil

Emit machine code and native executables from Lean — the inverse of
[`fire/lean-capstone`](https://github.com/fire/lean-capstone). lean-capstone
*decodes* bytes into instructions for any architecture Capstone understands
(amd64, arm64, riscv64, …); lean-anvil *encodes* instructions into bytes and
wraps them into runnable programs, both ahead-of-time (object/executable files)
and just-in-time (into executable memory), the way [asmjit](https://asmjit.com)
does in C++.

Correctness is checked by round-tripping through lean-capstone: every sequence
we emit is decoded back and its mnemonics/operands must match what we intended.
That is self-hosting one level below a C printer — the emitted bytes are the
artifact, and the decoder is the independent oracle.

## Status

- **amd64 encoder** (`Anvil.X64`): `mov r32, imm32`, `syscall`, `ret`, and the
  `exit(code)` / `return imm` leaves built from them. Growing.
- **AOT, lift-and-replace** (`Anvil.Template`): rather than serialise ELF/PE/Mach-O
  by hand, carry a real binary's header as a template (`templates/`), splice the
  emitted code in, and patch the size fields. The Linux x86-64 ELF template runs;
  `./a.out` exits with the emitted code. `elf64Exec` is kept only to mint a template.
- **JIT** (`Anvil.jitCall`, `ffi/jit.c`): asmjit's `JitRuntime` model — `mmap`
  a page RW, copy the bytes, `mprotect` to R+X (never W+X at once), clear the
  i-cache (needed on arm64/riscv64), call as `uint64_t(*)(void)`, `munmap`.
- **Round-trip oracle**: `demo` emits, decodes with Capstone, and prints both.

Build and run the demo (`lake build demo` compiles Capstone from source once):

```
lake exe demo a.out && ./a.out ; echo $?   # -> 42
```

## AOT vs JIT (the asmjit model, in Lean)

asmjit separates *what to emit* (an `Assembler`/`CodeHolder` producing a byte
buffer) from *where it goes* (a `Target`/`Runtime`). We mirror that:

- The **encoder** (`X64`, later `A64`, `RV64`) is pure: instruction → `List UInt8`.
  It has no idea whether the bytes become a file or a live page.
- A **JIT runtime** (`jitCall`) takes the buffer into executable memory and
  calls it in-process. Relocations are resolved against the chosen map address;
  for leaf code there are none. This is the low-latency path (per-tick codegen).
- An **AOT writer** (`elf64Exec`, later PE for Win64 and Mach-O for macOS)
  serialises the same buffer, plus a program/section table and an entry point,
  into a file the OS loader maps. This is the shippable path.

Because the encoder is shared, a function proved once is available both as a
JIT closure and as a symbol in a shipped binary; only the wrapper differs.

## Roadmap

1. amd64: the operand forms the MicroC kernel needs (reg/reg, reg/mem with a
   base+index, the ALU/shift/compare/branch set, `call`/`ret` with the SysV and
   Win64 ABIs). Decode-checked against Capstone.
2. arm64 and riscv64 encoders (Capstone already decodes both, so the oracle is
   free); pick ABI per target OS.
3. AOT formats: ELF (done), Win64 PE, macOS Mach-O (future).
4. Self-hosting: lower the proved Trust-Lean MicroC kernel
   (`hidama-logic-language/relations/kernel`) through this encoder to native
   code, so the kernel is proved in Lean *and* emitted by Lean — no external
   assembler or `slangc` in the trusted base, with Capstone as the byte oracle.
