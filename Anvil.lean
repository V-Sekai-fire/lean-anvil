/-! lean-asmjit: the inverse of lean-capstone. Encode machine code (amd64 to start; arm64/riscv64
    to follow) and wrap it into native executables (Linux ELF now; Win64 PE and macOS Mach-O later).
    Correctness is checked against lean-capstone: emitted bytes must decode back to the intended
    instructions (a machine-code round-trip, self-hosting one level below the C printer). -/
namespace Anvil

/-! ## Little-endian byte emission -/
def u16le (n : UInt16) : List UInt8 := [n.toUInt8, (n >>> 8).toUInt8]
def u32le (n : UInt32) : List UInt8 :=
  [n.toUInt8, (n >>> 8).toUInt8, (n >>> 16).toUInt8, (n >>> 24).toUInt8]
def u64le (n : UInt64) : List UInt8 :=
  (List.range 8).map (fun i => (n >>> (8 * i.toUInt64)).toUInt8)

/-! ## amd64 (x86-64) encoder — a minimal, growing instruction set. -/
namespace X64
/-- 32-bit general registers by encoding number. -/
inductive Reg | eax | ecx | edx | ebx | esp | ebp | esi | edi
  deriving Repr, DecidableEq
def Reg.num : Reg → UInt8
  | .eax => 0 | .ecx => 1 | .edx => 2 | .ebx => 3
  | .esp => 4 | .ebp => 5 | .esi => 6 | .edi => 7

/-- `mov <reg32>, imm32` — opcode B8+rd, then imm32 (no REX, 32-bit operand). -/
def movImm32 (r : Reg) (imm : UInt32) : List UInt8 := (0xB8 + r.num) :: u32le imm
/-- `syscall`. -/
def syscall : List UInt8 := [0x0F, 0x05]
/-- `ret`. -/
def ret : List UInt8 := [0xC3]
/-- A leaf returning `imm` in eax: `mov eax, imm; ret`. -/
def retImm32 (imm : UInt32) : List UInt8 := movImm32 .eax imm ++ ret
/-- `mov eax, edi` (copy the SysV first integer argument into the accumulator). -/
def movEaxEdi : List UInt8 := [0x89, 0xF8]
/-- `and eax, imm32`. -/  def andImm32 (i : UInt32) : List UInt8 := 0x25 :: u32le i
/-- `or eax, imm32`. -/   def orImm32  (i : UInt32) : List UInt8 := 0x0D :: u32le i
/-- `xor eax, imm32`. -/  def xorImm32 (i : UInt32) : List UInt8 := 0x35 :: u32le i
/-- `add eax, imm32`. -/  def addImm32 (i : UInt32) : List UInt8 := 0x05 :: u32le i
/-- `sub eax, imm32`. -/  def subImm32 (i : UInt32) : List UInt8 := 0x2D :: u32le i
/-- `shl eax, imm8`. -/   def shlImm8  (i : UInt8)  : List UInt8 := [0xC1, 0xE0, i]
/-- `shr eax, imm8`. -/   def shrImm8  (i : UInt8)  : List UInt8 := [0xC1, 0xE8, i]

/-- A Linux x86-64 `exit(code)` leaf: edi = code; eax = 60 (sys_exit); syscall. -/
def exitCode (code : UInt32) : List UInt8 :=
  movImm32 .edi code ++ movImm32 .eax 60 ++ syscall

/-! ### Wider set for compiling a full function (SysV; eax = accumulator, 64-bit for pointers). -/
inductive R64 | rax | rcx | rdx | rbx | rsp | rbp | rsi | rdi | r8 | r9
  deriving Repr, DecidableEq
def R64.num : R64 → UInt8
  | .rax=>0 | .rcx=>1 | .rdx=>2 | .rbx=>3 | .rsp=>4 | .rbp=>5 | .rsi=>6 | .rdi=>7 | .r8=>0 | .r9=>1
def R64.rex : R64 → Bool | .r8 | .r9 => true | _ => false

def prologue (frame : UInt32) : List UInt8 :=
  [0x55, 0x48, 0x89, 0xE5, 0x48, 0x81, 0xEC] ++ u32le frame   -- push rbp; mov rbp,rsp; sub rsp,frame
def epilogue : List UInt8 := [0x48, 0x89, 0xEC, 0x5D, 0xC3]   -- mov rsp,rbp; pop rbp; ret

/-- `mov [rbp - off], <arg reg64>` — spill an incoming 64-bit argument to its slot. -/
def spillArg (r : R64) (off : UInt32) : List UInt8 :=
  let rex : UInt8 := if r.rex then 0x4C else 0x48
  [rex, 0x89, 0x85 ||| (r.num <<< (3 : UInt8))] ++ u32le (0 - off)
/-- `mov eax, [rbp - off]` (32-bit local load). -/
def loadLocal (off : UInt32) : List UInt8 := [0x8B, 0x85] ++ u32le (0 - off)
/-- `mov [rbp - off], eax` (32-bit local store). -/
def storeLocal (off : UInt32) : List UInt8 := [0x89, 0x85] ++ u32le (0 - off)
/-- `mov rdx, [rbp - off]` (64-bit pointer load into rdx). -/
def loadPtrRdx (off : UInt32) : List UInt8 := [0x48, 0x8B, 0x95] ++ u32le (0 - off)
/-- JIT calling convention: rdi = pointer to a u64 argv. Load param `i` into its 32/64-bit slot:
    `mov rax, [rdi + 8*i]; mov [rbp - off], rax`. -/
def loadParamToSlot (i : UInt32) (off : UInt32) : List UInt8 :=
  [0x48, 0x8B, 0x87] ++ u32le (8 * i) ++ [0x48, 0x89, 0x85] ++ u32le (0 - off)
/-- `neg eax`. -/
def negEax : List UInt8 := [0xF7, 0xD8]

def movEcxEax : List UInt8 := [0x89, 0xC1]      -- mov ecx, eax
def pushRax   : List UInt8 := [0x50]
def popRax    : List UInt8 := [0x58]
def popRcx    : List UInt8 := [0x59]
/-- ALU `op eax, ecx`. -/
def addEaxEcx : List UInt8 := [0x01, 0xC8]
def subEaxEcx : List UInt8 := [0x29, 0xC8]
def andEaxEcx : List UInt8 := [0x21, 0xC8]
def orEaxEcx  : List UInt8 := [0x09, 0xC8]
def xorEaxEcx : List UInt8 := [0x31, 0xC8]
def imulEaxEcx: List UInt8 := [0x0F, 0xAF, 0xC1]
def shlEaxCl  : List UInt8 := [0xD3, 0xE0]
def shrEaxCl  : List UInt8 := [0xD3, 0xE8]
def cmpEaxEcx : List UInt8 := [0x39, 0xC8]
def testEaxEax: List UInt8 := [0x85, 0xC0]
def seteAlZx  : List UInt8 := [0x0F, 0x94, 0xC0, 0x0F, 0xB6, 0xC0]  -- sete al; movzx eax,al
def setbAlZx  : List UInt8 := [0x0F, 0x92, 0xC0, 0x0F, 0xB6, 0xC0]  -- setb al; movzx eax,al
/-- `mov eax, [rdx + rax*4]` (u32 array load; index in eax, base in rdx). -/
def loadIdx   : List UInt8 := [0x8B, 0x04, 0x82]
/-- `mov [rdx + rax*4], ecx` (u32 array store; index in eax, base in rdx, value in ecx). -/
def storeIdx  : List UInt8 := [0x89, 0x0C, 0x82]
end X64

/-! ## ELF64 executable writer (Linux, static, one PT_LOAD R+X segment). -/
def elf64Exec (code : List UInt8) : ByteArray :=
  let base : UInt64 := 0x400000
  let ehSize : UInt64 := 64
  let phSize : UInt64 := 56
  let headers := ehSize + phSize           -- 120
  let entry := base + headers
  let total := headers + (code.length.toUInt64)
  let eIdent : List UInt8 :=
    [0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0] ++ List.replicate 8 0  -- ELFMAG, 64-bit, LE, SYSV
  let eh : List UInt8 :=
    eIdent
    ++ u16le 2                              -- e_type = ET_EXEC
    ++ u16le 62                             -- e_machine = EM_X86_64
    ++ u32le 1                              -- e_version
    ++ u64le entry                          -- e_entry
    ++ u64le ehSize                         -- e_phoff = 64
    ++ u64le 0                              -- e_shoff
    ++ u32le 0                              -- e_flags
    ++ u16le ehSize.toUInt16                -- e_ehsize
    ++ u16le phSize.toUInt16                -- e_phentsize
    ++ u16le 1                              -- e_phnum
    ++ u16le 0 ++ u16le 0 ++ u16le 0        -- e_shentsize/shnum/shstrndx
  let ph : List UInt8 :=
    u32le 1                                 -- p_type = PT_LOAD
    ++ u32le 5                              -- p_flags = R+X
    ++ u64le 0                              -- p_offset
    ++ u64le base                           -- p_vaddr
    ++ u64le base                           -- p_paddr
    ++ u64le total                          -- p_filesz
    ++ u64le total                          -- p_memsz
    ++ u64le 0x1000                         -- p_align
  ⟨(eh ++ ph ++ code).toArray⟩

/-! ## JIT: run emitted bytes in-process (asmjit JitRuntime model, via FFI). -/
@[extern "lean_anvil_jit_call"]
opaque jitCallRaw (code : ByteArray) : UInt64
def jitCall (code : List UInt8) : UInt64 := jitCallRaw ⟨code.toArray⟩

/-- Run emitted bytes in-process passing SysV integer args: `scalars` then buffer pointers
    (buffers are the trailing parameters in every kernel function). Buffers are mutated in place. -/
@[extern "lean_anvil_jit_run"]
opaque jitRun (code : ByteArray) (argv : Array UInt32) (bufs : Array ByteArray)
    (bufPos : Array UInt32) : UInt64



/-! ## A tiny label assembler (two-pass) for branches and loops. -/
inductive Item
  | raw   : List UInt8 → Item   -- literal bytes
  | label : Nat → Item          -- a jump target id
  | jmp   : Nat → Item          -- jmp rel32  (E9)
  | jz    : Nat → Item          -- jz  rel32  (0F 84)

def Item.size : Item → Nat
  | .raw b => b.length | .label _ => 0 | .jmp _ => 5 | .jz _ => 6

/-- Resolve labels to byte offsets, then emit, patching rel32 = target - (here + len). -/
def rel32 (tgt here len : Nat) : UInt32 :=
  UInt32.ofNat (((tgt : Int) - (here + len) + 4294967296).toNat % 4294967296)

def assemble (items : List Item) : List UInt8 := Id.run do
  -- pass 1: label positions
  let mut pos := 0
  let mut labels : List (Nat × Nat) := []
  for it in items do
    match it with | .label n => labels := (n, pos) :: labels | _ => pure ()
    pos := pos + it.size
  -- pass 2: emit
  let mut out : List UInt8 := []
  let mut here := 0
  for it in items do
    let len := it.size
    match it with
    | .raw b => out := out ++ b
    | .label _ => pure ()
    | .jmp n => out := out ++ (0xE9 :: u32le (rel32 ((labels.lookup n).getD 0) here len))
    | .jz n => out := out ++ ([0x0F, 0x84] ++ u32le (rel32 ((labels.lookup n).getD 0) here len))
    here := here + len
  return out

/-! ## Container templates (lift and replace)

    Rather than synthesise ELF/PE/Mach-O headers field by field, carry a real binary's header
    bytes as a template, splice the emitted code in where the code goes, and patch the few size
    fields. `elf64Exec` below is kept only to *mint* a template once; the shipping path is
    `Template.link`, which lifts a checked-in template and replaces its code. New formats (Win64
    PE, macOS Mach-O) then need a template file, not a new writer. -/
structure Template where
  /-- Header bytes that precede the code (the "cave" is filled by `link`). -/
  header        : ByteArray
  /-- Virtual address at which the spliced code begins (entry / disasm base). -/
  codeVAddr     : UInt64
  /-- File offsets of u64 fields that must equal `header.size + code.length` (segment sizes). -/
  u64SizeFields : List Nat
  deriving Inhabited

/-- Write `v` as little-endian u64 at `off` in `b`. -/
def patchU64 (b : ByteArray) (off : Nat) (v : UInt64) : ByteArray := Id.run do
  let mut b := b
  for i in [0:8] do
    b := b.set! (off + i) ((v >>> (8 * i).toUInt64).toUInt8)
  return b

/-- Lift the template and replace its code region with `code`, patching the size fields. -/
def Template.link (t : Template) (code : List UInt8) : ByteArray :=
  let total := (t.header.size + code.length).toUInt64
  let hdr := t.u64SizeFields.foldl (fun b off => patchU64 b off total) t.header
  hdr ++ ⟨code.toArray⟩

/-- Load a template from a checked-in header file. -/
def Template.ofFile (path : System.FilePath) (codeVAddr : UInt64)
    (u64SizeFields : List Nat) : IO Template := do
  return { header := (← IO.FS.readBinFile path), codeVAddr, u64SizeFields }

/-- The Linux x86-64 ELF template: a 120-byte header (`elf64Exec []`), code at vaddr 0x400078,
    with p_filesz/p_memsz (program-header offsets 32/40, i.e. file offsets 96/104) patched. -/
def elfLinuxAmd64 (templatePath : System.FilePath := "templates/linux-amd64.elf") : IO Template :=
  Template.ofFile templatePath 0x400078 [96, 104]

end Anvil
