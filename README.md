# lean-anvil

Emit machine code and native executables from Lean — the inverse of
[`fire/lean-capstone`](https://github.com/fire/lean-capstone). lean-capstone
*decodes* bytes into instructions for any architecture Capstone understands
(amd64, arm64, riscv64, …); lean-anvil *encodes* instructions into bytes and
forges them into runnable programs, both ahead-of-time and just-in-time, the way
[asmjit](https://asmjit.com) does in C++.

## Overview

The **encoder** (`Anvil.X64`, later `A64`/`RV64`) is pure — instruction →
`List UInt8` — with no idea where the bytes go. Two wrappers take it from there,
the asmjit split of *what to emit* from *where it goes*:

- **JIT** (`Anvil.jitCall`, `ffi/jit.c`): asmjit's `JitRuntime` model — `mmap` a
  page RW, copy the bytes, `mprotect` to R+X (never W+X), clear the i-cache (for
  arm64/riscv64), call as `uint64_t(*)(void)`, `munmap`. The low-latency path.
- **AOT, lift-and-replace** (`Anvil.Template`): rather than serialise ELF/PE/
  Mach-O headers by hand, carry a real binary's header as a template
  (`templates/`), splice the emitted code in where the code goes, and patch the
  size fields. The Linux x86-64 ELF template runs; `./a.out` exits with the
  emitted code. A new format becomes a template file, not a new serialiser.

Correctness is checked by round-tripping through lean-capstone: every sequence
emitted is decoded back and must match what was intended — self-hosting one
level below a C printer, with the decoder as an independent oracle. The `demo`
emits an `exit(42)` ELF and a JIT `return 42` leaf, decoding both with Capstone:

```
lake exe demo a.out && ./a.out ; echo $?   # -> 42
```

(`lake build demo` compiles Capstone from source once.) The roadmap: grow the
amd64 operand/ABI set the proved Trust-Lean MicroC kernel needs, add arm64 and
riscv64 encoders (Capstone decodes both, so the oracle is free) and PE/Mach-O
templates, then lower
[`hidama-logic-language`](https://github.com/V-Sekai-fire/hidama-logic-language)'s
proved MicroC kernel through this encoder to native code — proved in Lean *and*
emitted by Lean, no external assembler in the trusted base.
