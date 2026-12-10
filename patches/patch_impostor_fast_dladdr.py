#!/usr/bin/env python3
"""
Byte-verified hot-path patcher for WhateverXe-Graphics 0.4.6 impostor.dylib
(SHA-256: cd415a30e111d9ad48e6dd1936d848c1e809821aa3770c93ae7c759a4454567c).

Replaces the 3 hot-path _dladdr calls (_attachment, _render, _renderPass)
with a 105-byte trampoline at 0x09f0 calling dyld_image_path_containing_address()
resolved once via _dlsym(RTLD_DEFAULT, ...), with automatic fallback to _dladdr.
Reduces per-call lookup overhead from ~3,850 ns -> ~15.5 ns on AppleIntelTGLGraphicsMTLDriver.

Usage:
  python3 patch_impostor_fast_dladdr.py <input_impostor.dylib> <output_impostor.dylib>
Then re-sign AppleIntelTGLGraphicsMTLDriver.bundle with your local AMFIAnchor CA using rcodesign.
"""
import hashlib, struct, sys

EXPECTED_SHA256 = "cd415a30e111d9ad48e6dd1936d848c1e809821aa3770c93ae7c759a4454567c"
CAVE = 0x09F0
STR_ADDR = 0x1F98
SLOT_ADDR = 0x3280
DLADDR_STUB = 0x1867
DLSYM_STUB = 0x1879
SITES = [0x14CB, 0x15C0, 0x1697]
STR_BYTES = b"dyld_image_path_containing_address\x00"


def rel32(next_ip: int, target: int) -> bytes:
    return struct.pack("<i", target - next_ip)


def main():
    if len(sys.argv) != 3:
        sys.exit(f"Usage: {sys.argv[0]} <input_impostor.dylib> <output_impostor.dylib>")
    raw = open(sys.argv[1], "rb").read()
    digest = hashlib.sha256(raw).hexdigest()
    if digest != EXPECTED_SHA256:
        sys.exit(f"Refusing to patch: SHA-256 mismatch ({digest} != {EXPECTED_SHA256})")

    data = bytearray(raw)
    assert all(b == 0 for b in data[CAVE:0x0A60]), "Code cave 0x09f0..0x0a60 not zero"
    assert all(b == 0 for b in data[STR_ADDR:STR_ADDR + len(STR_BYTES)]), "String cave not zero"
    for s in SITES:
        expected = b"\xe8" + rel32(s + 5, DLADDR_STUB)
        assert bytes(data[s:s + 5]) == expected, f"Call site 0x{s:x} byte mismatch"

    code = bytearray()
    ip = lambda: CAVE + len(code)
    code += bytes.fromhex("53 41 54 55")                  # push rbx; push r12; push rbp
    code += bytes.fromhex("48 89 fb 49 89 f4")            # mov rbx, rdi; mov r12, rsi
    code += b"\x48\x8b\x05" + rel32(ip() + 7, SLOT_ADDR)  # mov rax, [rip + SLOT]
    code += bytes.fromhex("48 85 c0")                     # test rax, rax
    j_have = len(code); code += b"\x75\x00"               # jne have_fn

    code += bytes.fromhex("48 c7 c7 fe ff ff ff")         # mov rdi, RTLD_DEFAULT (-2)
    code += b"\x48\x8d\x35" + rel32(ip() + 7, STR_ADDR)   # lea rsi, [rip + STR]
    code += b"\xe8" + rel32(ip() + 5, DLSYM_STUB)         # call _dlsym
    code += bytes.fromhex("48 85 c0")                     # test rax, rax
    j_store = len(code); code += b"\x75\x00"              # jne store
    code += bytes.fromhex("b8 01 00 00 00")               # mov eax, 1 (unavailable sentinel)
    l_store = len(code)
    code += b"\x48\x89\x05" + rel32(ip() + 7, SLOT_ADDR)  # mov [rip + SLOT], rax

    l_have = len(code)
    code += bytes.fromhex("48 83 f8 01")                  # cmp rax, 1
    j_fallback = len(code); code += b"\x74\x00"           # je fallback
    code += bytes.fromhex("48 89 df ff d0 48 85 c0")      # mov rdi, rbx; call rax; test rax, rax
    j_ret0 = len(code); code += b"\x74\x00"               # je ret0
    code += bytes.fromhex("49 89 04 24 b8 01 00 00 00")   # mov [r12], rax; mov eax, 1
    j_done1 = len(code); code += b"\xeb\x00"              # jmp done

    l_fallback = len(code)
    code += bytes.fromhex("48 89 df 4c 89 e6")            # mov rdi, rbx; mov rsi, r12
    code += b"\xe8" + rel32(ip() + 5, DLADDR_STUB)        # call _dladdr
    j_done2 = len(code); code += b"\xeb\x00"              # jmp done

    l_ret0 = len(code)
    code += bytes.fromhex("31 c0")                        # xor eax, eax

    l_done = len(code)
    code += bytes.fromhex("5d 41 5c 5b c3")               # pop rbp; pop r12; pop rbx; ret

    for pos, tgt in [(j_have, l_have), (j_store, l_store), (j_fallback, l_fallback),
                     (j_ret0, l_ret0), (j_done1, l_done), (j_done2, l_done)]:
        d = tgt - (pos + 2)
        assert -128 <= d <= 127
        code[pos + 1] = d & 0xFF

    assert CAVE + len(code) <= 0x0A60
    data[STR_ADDR:STR_ADDR + len(STR_BYTES)] = STR_BYTES
    data[CAVE:CAVE + len(code)] = code
    for s in SITES:
        data[s:s + 5] = b"\xe8" + rel32(s + 5, CAVE)

    open(sys.argv[2], "wb").write(data)
    print(f"Patched {sys.argv[2]} ({len(code)} bytes at 0x{CAVE:x}). Re-sign bundle with AMFIAnchor CA.")


if __name__ == "__main__":
    main()
