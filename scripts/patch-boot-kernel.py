#!/usr/bin/env python3
"""Prepare a copy of the Asterinas kernel ELF for Limine's multiboot2 loader.

Only the copy placed in the boot image is edited; the kernel derivation and the
original `asterinas-osdk-bin.elf` used by direct QEMU -kernel boot are never
modified. Two edits are required by the boot path we verified:

  1. e_machine is restored to EM_X86_64 (0x3e). cargo-osdk patches the ELF
     machine field to EM_386 (0x03) so that QEMU's -kernel multiboot loader
     accepts the payload. Limine decides whether an ELF is 32-bit or 64-bit
     from e_machine, so leaving EM_386 there makes it load a 64-bit kernel as
     32-bit. This is a 2-byte patch at file offset 18.

  2. The .multiboot2_header section is rewritten:
       * Request a graphical framebuffer (header tag type 5, optional, default
         1024x768x32). Limine 12's BIOS multiboot2 loader always appends a
         framebuffer tag to the multiboot information. Without a framebuffer
         header tag it picks EGA text mode at 0xb8000, and Asterinas'
         framebuffer component panics in IoMem::acquire (AccessDenied) on that
         address, which it does not consider MMIO. With the framebuffer header
         tag Limine sets a VBE mode whose framebuffer lives in PCI MMIO space,
         which Asterinas can map (or, failing that, the kernel boots without a
         framebuffer).
       * Drop the information-request tag. The Asterinas header asks for
         Multiboot2 memory-map (6) and ACPI_NEW/RSDP (15) tags, both as
         required. Limine 12's BIOS loader panics with
         "multiboot2: XSDP requested but not found" because it cannot find a
         revision-2 RSDP in the BIOS memory area. Asterinas does not need the
         ACPI tag: without it acpi_arg() falls back to ScanBios, the same path
         used by direct QEMU -kernel boot. Limine always supplies the memory
         map, command line, module and bootloader-name tags, so dropping the
         whole information-request tag (rather than only request 15) is safe.
       * Drop the entry-address tag: it points at the same address as the ELF
         entry point, and Limine falls back to e_entry when no entry tag is
         present. The script refuses to drop it if the two ever differ.
     The new header fits in the original section (0x30 <= 0x38 bytes), keeps
     the magic and architecture, and recomputes header_length and checksum.

Usage: patch-boot-kernel.py <elf-in-place> [--framebuffer WIDTHxHEIGHTxDEPTH]
"""

import argparse
import struct
import sys

EM_X86_64 = 0x3E
MB2_MAGIC = 0xE85250D6
MB2_HEADER_TAG_END = 0
MB2_HEADER_TAG_INFORMATION_REQUEST = 1
MB2_HEADER_TAG_ENTRY_ADDRESS = 3
MB2_HEADER_TAG_FRAMEBUFFER = 5
MB2_HEADER_TAG_OPTIONAL = 1
MB2_HEADER_TAG_ALIGN = 8


def align_up(value, alignment):
    return (value + alignment - 1) & ~(alignment - 1)


def cstring(buf, offset):
    end = buf.find(b"\0", offset)
    if end < 0:
        raise ValueError("unterminated string in section header string table")
    return buf[offset:end].decode("utf-8", "replace")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("elf", help="ELF file to patch in place")
    parser.add_argument(
        "--framebuffer",
        default="1024x768x32",
        help="requested framebuffer mode WIDTHxHEIGHTxDEPTH (default 1024x768x32)",
    )
    args = parser.parse_args()

    try:
        fw, fh, fd = (int(part) for part in args.framebuffer.lower().split("x"))
    except ValueError:
        sys.exit("bad --framebuffer value, expected WIDTHxHEIGHTxDEPTH")

    with open(args.elf, "rb") as f:
        data = bytearray(f.read())

    if data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        sys.exit("not an ELF64 little-endian file")

    e_entry = struct.unpack_from("<Q", data, 24)[0]
    old_machine = struct.unpack_from("<H", data, 18)[0]
    e_shoff = struct.unpack_from("<Q", data, 40)[0]
    e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", data, 58)
    if e_shoff == 0 or e_shnum == 0 or e_shentsize < 64:
        sys.exit("ELF has no usable section header table")

    sections = []
    for index in range(e_shnum):
        base = e_shoff + index * e_shentsize
        if base + 64 > len(data):
            sys.exit("section header table runs past end of file")
        sh_name, sh_type = struct.unpack_from("<II", data, base)
        sh_offset, sh_size = struct.unpack_from("<QQ", data, base + 24)
        sections.append((sh_name, sh_type, sh_offset, sh_size))

    if e_shstrndx >= len(sections):
        sys.exit("invalid section name string table index")
    shstr_off, shstr_size = sections[e_shstrndx][2], sections[e_shstrndx][3]
    if shstr_off + shstr_size > len(data):
        sys.exit("section name string table runs past end of file")
    shstr = data[shstr_off : shstr_off + shstr_size]

    target = None
    for sh_name, _sh_type, sh_offset, sh_size in sections:
        if sh_name >= len(shstr):
            sys.exit("section name offset outside string table")
        if cstring(shstr, sh_name) == ".multiboot2_header":
            target = (sh_offset, sh_size)
            break
    if target is None:
        sys.exit(".multiboot2_header section not found")
    header_off, header_size = target
    if header_size < 16 or header_off + header_size > len(data):
        sys.exit(".multiboot2_header section runs past end of file or is too small")

    magic, arch, header_length, checksum = struct.unpack_from(
        "<IIII", data, header_off
    )
    if magic != MB2_MAGIC:
        sys.exit("bad multiboot2 header magic")
    if (magic + arch + header_length + checksum) & 0xFFFFFFFF:
        sys.exit("bad multiboot2 header checksum")
    if header_length < 16 or header_length > header_size:
        sys.exit("multiboot2 header length is outside its section")

    pos = 16
    entry_tag = None
    seen_tags = []
    while pos < header_length:
        if pos + 8 > header_length:
            sys.exit("truncated multiboot2 header tag")
        tag_type, tag_flags, tag_size = struct.unpack_from(
            "<HHI", data, header_off + pos
        )
        if tag_size < 8 or pos + tag_size > header_length:
            sys.exit("malformed multiboot2 header tag")
        seen_tags.append(tag_type)
        if tag_type == MB2_HEADER_TAG_ENTRY_ADDRESS:
            if tag_size < 12:
                sys.exit("malformed entry address tag")
            entry_tag = struct.unpack_from("<I", data, header_off + pos + 8)[0]
        if tag_type == MB2_HEADER_TAG_END:
            break
        pos = align_up(pos + tag_size, MB2_HEADER_TAG_ALIGN)

    allowed = {
        MB2_HEADER_TAG_END,
        MB2_HEADER_TAG_INFORMATION_REQUEST,
        MB2_HEADER_TAG_ENTRY_ADDRESS,
        MB2_HEADER_TAG_FRAMEBUFFER,
    }
    if MB2_HEADER_TAG_END not in seen_tags:
        sys.exit("multiboot2 header has no terminating end tag")
    unexpected = sorted({t for t in seen_tags if t not in allowed})
    if unexpected:
        sys.exit(
            "unexpected multiboot2 header tags %s; refusing to rewrite a header "
            "this script does not understand" % unexpected
        )
    if entry_tag is not None and entry_tag != e_entry:
        sys.exit(
            "multiboot2 entry tag 0x%x differs from ELF e_entry 0x%x; refusing "
            "to drop the entry tag" % (entry_tag, e_entry)
        )

    # Build the replacement header: 16-byte header, framebuffer tag, padding to
    # an 8-byte boundary, end tag.
    new_header = bytearray(
        struct.pack(
            "<IIII",
            MB2_MAGIC,
            arch,
            0,
            0,
        )
    )
    new_header += struct.pack(
        "<HHIIII",
        MB2_HEADER_TAG_FRAMEBUFFER,
        MB2_HEADER_TAG_OPTIONAL,
        20,
        fw,
        fh,
        fd,
    )
    while len(new_header) % MB2_HEADER_TAG_ALIGN:
        new_header.append(0)
    new_header += struct.pack("<HHI", MB2_HEADER_TAG_END, 0, 8)
    new_length = len(new_header)
    if new_length > header_size:
        sys.exit("rewritten multiboot2 header does not fit its section")
    new_checksum = (-(MB2_MAGIC + arch + new_length)) & 0xFFFFFFFF
    struct.pack_into(
        "<IIII", new_header, 0, MB2_MAGIC, arch, new_length, new_checksum
    )

    data[header_off : header_off + new_length] = new_header
    data[header_off + new_length : header_off + header_size] = bytes(
        header_size - new_length
    )

    # e_machine: EM_386 (set by cargo-osdk) -> EM_X86_64, as Limine reads the
    # ELF bitness from this field.
    struct.pack_into("<H", data, 18, EM_X86_64)

    with open(args.elf, "wb") as f:
        f.write(data)

    print(
        "patch-boot-kernel: e_machine 0x%02x -> 0x%02x, multiboot2 header "
        "0x%x -> 0x%x bytes, framebuffer %dx%dx%d"
        % (old_machine, EM_X86_64, header_length, new_length, fw, fh, fd)
    )


if __name__ == "__main__":
    main()
