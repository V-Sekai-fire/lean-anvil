import Lake
open Lake DSL System

package «lean-asmjit» where

require «lean-capstone» from git
  "https://github.com/fire/lean-capstone.git" @ "HEAD"

@[default_target] lean_lib Asmjit

-- JIT shim: mmap/mprotect/call emitted bytes in-process (asmjit JitRuntime model).
target jitO pkg : FilePath := do
  let oFile := pkg.buildDir / "ffi" / "jit.o"
  let src ← inputTextFile <| pkg.dir / "ffi" / "jit.c"
  buildO oFile src #["-I", (← getLeanIncludeDir).toString] #["-fPIC", "-O2"] "cc" getLeanTrace

extern_lib libasmjitjit pkg := do
  let name := nameToStaticLib "asmjitjit"
  let o ← jitO.fetch
  buildStaticLib (pkg.staticLibDir / name) #[o]

-- Round-trip + AOT (ELF) + JIT demo.
lean_exe demo where
  root := `Demo
  moreLinkArgs := #["-Wl,--start-group",
    ".lake/packages/lean-capstone/thirdparty/capstone/lib/libcapstone.a",
    "-Wl,--end-group"]
