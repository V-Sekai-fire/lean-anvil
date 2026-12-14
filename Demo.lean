import Anvil
import Capstone

open Anvil

/-- `demo --mint-template PATH` writes the ELF header template (lift source) once.
    Otherwise: emit a Linux x86-64 `exit(42)`, show Capstone decoding the exact bytes
    (the round-trip oracle), link it into the template, and also JIT a `return 42` leaf. -/
def main (args : List String) : IO Unit := do
  match args with
  | ["--mint-template", path] =>
    IO.FS.writeBinFile path (elf64Exec [])   -- 120-byte header, sizes patched by link
    IO.println s!"minted template {path} ({(elf64Exec []).size} bytes)"
  | _ =>
    let tpl ← elfLinuxAmd64
    let code := X64.exitCode 42
    let bytes : ByteArray := ⟨code.toArray⟩
    IO.println s!"emitted {code.length} bytes; Capstone decodes:"
    for i in Capstone.disasm .x86 Capstone.Mode.b64 bytes tpl.codeVAddr.toNat do
      IO.println s!"  0x{String.ofList (Nat.toDigits 16 i.addr)}  {i.mnemonic} {i.ops}"
    let out := args.headD "a.out"
    IO.FS.writeBinFile out (tpl.link code)
    IO.println s!"linked {out} ({(tpl.link code).size} bytes) from template"
    -- JIT: emit a `return 42` leaf, decode it, run it in-process.
    let fn := X64.retImm32 42
    IO.println "jit leaf (mov eax, 42; ret):"
    for i in Capstone.disasm .x86 Capstone.Mode.b64 ⟨fn.toArray⟩ 0 do
      IO.println s!"  {i.mnemonic} {i.ops}"
    IO.println s!"jitCall returned {jitCall fn}"
