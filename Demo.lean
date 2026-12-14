import Asmjit
import Capstone

open Asmjit

/-- Emit a Linux x86-64 `exit(42)`, show that Capstone decodes the exact bytes we emitted
    (the self-hosting round-trip oracle), then write a runnable ELF executable. -/
def main (args : List String) : IO Unit := do
  let code := X64.exitCode 42
  let bytes : ByteArray := ⟨code.toArray⟩
  -- 1. Round-trip: decode the emitted bytes with Capstone (statically-linked, multi-arch).
  let insns := Capstone.disasm .x86 Capstone.Mode.b64 bytes 0x400078
  IO.println s!"emitted {code.length} bytes; Capstone decodes:"
  for i in insns do
    IO.println s!"  0x{String.ofList (Nat.toDigits 16 i.addr)}  {i.mnemonic} {i.ops}"
  -- 2. Write the ELF executable.
  let out := (args.headD "a.out")
  IO.FS.writeBinFile out (elf64Exec code)
  IO.println s!"wrote {out} ({(elf64Exec code).size} bytes)"
  -- 3. JIT: emit a leaf `return 42`, decode it, run it in-process.
  let fn := X64.retImm32 42
  let fnBytes : ByteArray := ⟨fn.toArray⟩
  IO.println "jit leaf (mov eax, 42; ret):"
  for i in Capstone.disasm .x86 Capstone.Mode.b64 fnBytes 0 do
    IO.println s!"  {i.mnemonic} {i.ops}"
  IO.println s!"jitCall returned {jitCall fn}"
