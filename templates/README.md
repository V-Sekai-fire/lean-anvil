# Container templates (lift and replace)

Real binary headers used as templates: `Anvil.Template.link` lifts one, splices the
emitted code where the code goes, and patches the size fields. This avoids writing a
full ELF/PE/Mach-O serialiser — a new format needs a template file here, not new code.

- `linux-amd64.elf` — a 120-byte static ELF header (one R+X `PT_LOAD`), code at vaddr
  `0x400078`; `elfLinuxAmd64` patches `p_filesz`/`p_memsz`. Minted by
  `demo --mint-template templates/linux-amd64.elf`.

Future: `win64-amd64.exe` (PE) and `macos-arm64` (Mach-O) drop in here when needed.
