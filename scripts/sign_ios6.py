#!/usr/bin/env python3
"""
sign_ios6.py — Pure iOS 6.1.3-compatible ad-hoc Mach-O SHA-1 code signer & verifier.

Why this exists:
Modern Procursus ldid (bundled with current Theos) writes a CodeDirectory v0x20400
(CS_SUPPORTSEXECSEG), DER entitlements (0xFADE7172), nSpecial=7, and an alternate
SHA-256 CodeDirectory (0x1000). Legacy iOS 6.1.3 XNU / AMFI expects a SHA-1
CodeDirectory (version 0x20100, CS_SUPPORTSSCATTER, hashType=1, nSpecial<=5) and
rejects newer signature layouts with immediate SIGKILL (Killed: 9) on launch.

Usage:
  Sign:   python3 scripts/sign_ios6.py <macho_binary> <bundle_id> [entitlements.plist]
  Verify: python3 scripts/sign_ios6.py --verify <macho_binary>
"""

import hashlib
import math
import os
import struct
import sys

MH_MAGIC = 0xFEEDFACE
LC_SEGMENT = 0x1
LC_LOAD_DYLIB = 0xC
LC_LOAD_WEAK_DYLIB = 0x18
LC_CODE_SIGNATURE = 0x1D
LC_VERSION_MIN_IPHONEOS = 0x25
LC_DYLD_INFO = 0x22
LC_DYLD_INFO_ONLY = 0x80000022

CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_CODEDIRECTORY = 0xFADE0C02
CSMAGIC_EMBEDDED_ENTITLEMENTS = 0xFADE7171

CSSLOT_CODEDIRECTORY = 0x0
CSSLOT_ENTITLEMENTS = 0x5

CS_VERSION_IOS6 = 0x00020100  # CS_SUPPORTSSCATTER (iOS 6.x native)
CS_ADHOC = 0x00000002
CS_HASHTYPE_SHA1 = 1
PAGE_SHIFT = 12
PAGE_SIZE = 1 << PAGE_SHIFT  # 4096 bytes

# Networking symbols that lived in Foundation.framework on iOS 6.1.3,
# NOT in CFNetwork.framework (Apple moved them from Foundation to CFNetwork in iOS 7/8).
FOUNDATION_ONLY_ON_IOS6 = {
    "_NSURLAuthenticationMethodServerTrust",
    "_OBJC_CLASS_$_NSURLConnection",
    "_OBJC_CLASS_$_NSMutableURLRequest",
    "_OBJC_CLASS_$_NSURLRequest",
    "_OBJC_CLASS_$_NSHTTPURLResponse",
    "_OBJC_CLASS_$_NSURLResponse",
    "_OBJC_CLASS_$_NSURLCredential",
}

# Symbols introduced in iOS 7-13+ that do NOT exist on iOS 6.1.3 and would crash dyld at launch.
FORBIDDEN_POST_IOS6_SYMBOLS = {
    "_getentropy",
    "_clock_gettime",
    "_memset_s",
    "_explicit_bzero",
    "_os_log_type_enabled",
    "_os_unfair_lock_lock",
    "___chkstk_darwin",
    "_objc_alloc",
    "_objc_alloc_init",
    "_objc_opt_class",
    "_objc_opt_new",
    "_objc_opt_isKindOfClass",
    "_objc_opt_respondsToSelector",
}


def align_up(val, align):
    return (val + align - 1) & ~(align - 1)


def read_uleb128(buf, pos):
    val = 0
    shift = 0
    while True:
        b = buf[pos]
        pos += 1
        val |= (b & 0x7F) << shift
        if (b & 0x80) == 0:
            break
        shift += 7
    return val, pos


def skip_sleb128(buf, pos):
    while True:
        b = buf[pos]
        pos += 1
        if (b & 0x80) == 0:
            break
    return pos


def parse_bind_opcodes(buf, start, size, dylibs):
    pos = start
    end = start + size
    ordinal = 0
    sym = ""
    bindings = set()
    while pos < end:
        byte = buf[pos]
        pos += 1
        op = byte & 0xF0
        imm = byte & 0x0F
        if op == 0x00:  # DONE
            pass
        elif op == 0x10:  # SET_DYLIB_ORDINAL_IMM
            ordinal = imm
        elif op == 0x20:  # SET_DYLIB_ORDINAL_ULEB
            ordinal, pos = read_uleb128(buf, pos)
        elif op == 0x30:  # SET_DYLIB_SPECIAL_IMM
            ordinal = -imm
        elif op == 0x40:  # SET_SYMBOL_TRAILING_FLAGS_IMM
            nul = buf.index(0, pos)
            sym = buf[pos:nul].decode("ascii", errors="replace")
            pos = nul + 1
        elif op == 0x50:  # SET_TYPE_IMM
            pass
        elif op == 0x60:  # SET_ADDEND_SLEB
            pos = skip_sleb128(buf, pos)
        elif op == 0x70:  # SET_SEGMENT_AND_OFFSET_ULEB
            _, pos = read_uleb128(buf, pos)
        elif op == 0x80:  # ADD_ADDR_ULEB
            _, pos = read_uleb128(buf, pos)
        elif op == 0x90:  # DO_BIND
            if 1 <= ordinal <= len(dylibs):
                bindings.add((dylibs[ordinal - 1], sym))
        elif op == 0xA0:  # DO_BIND_ADD_ADDR_ULEB
            if 1 <= ordinal <= len(dylibs):
                bindings.add((dylibs[ordinal - 1], sym))
            _, pos = read_uleb128(buf, pos)
        elif op == 0xB0:  # DO_BIND_ADD_ADDR_IMM_SCALED
            if 1 <= ordinal <= len(dylibs):
                bindings.add((dylibs[ordinal - 1], sym))
        elif op == 0xC0:  # DO_BIND_ULEB_TIMES_SKIPPING_ULEB
            if 1 <= ordinal <= len(dylibs):
                bindings.add((dylibs[ordinal - 1], sym))
            _, pos = read_uleb128(buf, pos)
            _, pos = read_uleb128(buf, pos)
    return bindings


def parse_macho_32(data):
    magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags = struct.unpack_from("<7I", data, 0)
    if magic != MH_MAGIC:
        raise RuntimeError(f"Expected 32-bit thin Mach-O (0xFEEDFACE), got 0x{magic:08X}")

    info = {
        "cputype": cputype,
        "cpusubtype": cpusubtype,
        "filetype": filetype,
        "ncmds": ncmds,
        "sizeofcmds": sizeofcmds,
        "flags": flags,
        "linkedit_cmd_off": None,
        "linkedit_fileoff": None,
        "cs_cmd_off": None,
        "cs_dataoff": None,
        "cs_datasize": None,
        "min_ios": None,
        "sdk": None,
        "dylibs": [],
        "bind_range": (0, 0),
        "lazy_range": (0, 0),
    }

    off = 28
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<2I", data, off)
        if cmd == LC_SEGMENT:
            segname = data[off + 8 : off + 24].split(b"\x00", 1)[0].decode("ascii", errors="replace")
            if segname == "__LINKEDIT":
                info["linkedit_cmd_off"] = off
                info["linkedit_fileoff"] = struct.unpack_from("<I", data, off + 32)[0]
        elif cmd == LC_CODE_SIGNATURE:
            info["cs_cmd_off"] = off
            info["cs_dataoff"], info["cs_datasize"] = struct.unpack_from("<2I", data, off + 8)
        elif cmd == LC_VERSION_MIN_IPHONEOS:
            ver, sdk = struct.unpack_from("<2I", data, off + 8)
            info["min_ios"] = ((ver >> 16) & 0xFFFF, (ver >> 8) & 0xFF, ver & 0xFF)
            info["sdk"] = ((sdk >> 16) & 0xFFFF, (sdk >> 8) & 0xFF, sdk & 0xFF)
        elif cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB):
            str_off = struct.unpack_from("<I", data, off + 8)[0]
            raw = data[off + str_off : off + cmdsize].split(b"\x00", 1)[0]
            info["dylibs"].append(raw.decode("ascii", errors="replace"))
        elif cmd in (LC_DYLD_INFO, LC_DYLD_INFO_ONLY):
            _, _, bind_off, bind_size, _, _, lazy_off, lazy_size = struct.unpack_from("<8I", data, off + 8)
            info["bind_range"] = (bind_off, bind_size)
            info["lazy_range"] = (lazy_off, lazy_size)
        off += cmdsize

    return info


def build_superblob(code_bytes, bundle_id, ent_xml_bytes=None):
    code_limit = len(code_bytes)
    n_code_slots = math.ceil(code_limit / PAGE_SIZE)
    ident_bytes = bundle_id.encode("utf-8") + b"\x00"

    ent_blob = None
    n_special_slots = 0
    if ent_xml_bytes:
        ent_blob = struct.pack(">2I", CSMAGIC_EMBEDDED_ENTITLEMENTS, 8 + len(ent_xml_bytes)) + ent_xml_bytes
        n_special_slots = 5  # Slot -5 = CSSLOT_ENTITLEMENTS

    # CS_CodeDirectory header for version 0x20100 (CS_SUPPORTSSCATTER) is 48 bytes
    cd_header_size = 48
    ident_offset = cd_header_size
    hash_offset = ident_offset + len(ident_bytes) + n_special_slots * 20
    cd_length = hash_offset + n_code_slots * 20

    # Compute special slots: -5, -4, -3, -2, -1
    special_hashes = b""
    if n_special_slots == 5:
        ent_hash = hashlib.sha1(ent_blob).digest()
        special_hashes = ent_hash + (b"\x00" * 20 * 4)

    # Compute SHA-1 page hashes
    code_hashes = bytearray()
    for i in range(n_code_slots):
        start = i * PAGE_SIZE
        end = min(start + PAGE_SIZE, code_limit)
        code_hashes.extend(hashlib.sha1(code_bytes[start:end]).digest())

    cd_header = struct.pack(
        ">9I4B2I",
        CSMAGIC_CODEDIRECTORY,
        cd_length,
        CS_VERSION_IOS6,
        CS_ADHOC,
        hash_offset,
        ident_offset,
        n_special_slots,
        n_code_slots,
        code_limit,
        20,                # hashSize (SHA-1)
        CS_HASHTYPE_SHA1,  # hashType
        0,                 # spare1 / platform
        PAGE_SHIFT,        # pageSize = 2^12 = 4096
        0,                 # spare2
        0,                 # scatterOffset
    )
    cd_blob = cd_header + ident_bytes + special_hashes + bytes(code_hashes)

    blobs = [(CSSLOT_CODEDIRECTORY, cd_blob)]
    if ent_blob is not None:
        blobs.append((CSSLOT_ENTITLEMENTS, ent_blob))

    header_size = 12 + len(blobs) * 8
    total_len = header_size + sum(len(b) for _, b in blobs)

    index = bytearray()
    payload = bytearray()
    cur_off = header_size
    for slot_type, blob in blobs:
        index.extend(struct.pack(">2I", slot_type, cur_off))
        payload.extend(blob)
        cur_off += len(blob)

    return struct.pack(">3I", CSMAGIC_EMBEDDED_SIGNATURE, total_len, len(blobs)) + bytes(index) + bytes(payload)


def sign_binary(bin_path, bundle_id, ent_path=None):
    with open(bin_path, "rb") as f:
        raw = bytearray(f.read())

    info = parse_macho_32(raw)
    if info["linkedit_cmd_off"] is None:
        raise RuntimeError("__LINKEDIT segment not found")
    if info["cs_cmd_off"] is None:
        raise RuntimeError("LC_CODE_SIGNATURE not found (run ldid first to allocate load command)")

    code_limit = info["cs_dataoff"]
    ent_xml = None
    if ent_path and os.path.isfile(ent_path):
        with open(ent_path, "rb") as ef:
            ent_xml = ef.read()

    # Build once with placeholder header to determine exact signature size
    code_buf = bytearray(raw[:code_limit])
    dummy_sb = build_superblob(code_buf, bundle_id, ent_xml)
    sig_size = align_up(len(dummy_sb), 16)

    # Update LC_CODE_SIGNATURE.datasize and __LINKEDIT.filesize/vmsize BEFORE hashing page 0
    struct.pack_into("<I", code_buf, info["cs_cmd_off"] + 12, sig_size)
    new_filesize = (code_limit + sig_size) - info["linkedit_fileoff"]
    new_vmsize = align_up(new_filesize, 0x4000)
    struct.pack_into("<I", code_buf, info["linkedit_cmd_off"] + 28, new_vmsize)
    struct.pack_into("<I", code_buf, info["linkedit_cmd_off"] + 36, new_filesize)

    # Recompute SuperBlob with finalized header bytes so page 0 hash matches 100%
    final_sb = build_superblob(code_buf, bundle_id, ent_xml)
    if len(final_sb) < sig_size:
        final_sb += b"\x00" * (sig_size - len(final_sb))

    with open(bin_path, "wb") as f:
        f.write(code_buf)
        f.write(final_sb)

    print(f"[sign_ios6] Signed {bin_path}: ident={bundle_id}, ver=0x{CS_VERSION_IOS6:X}, "
          f"flags=0x{CS_ADHOC:X}, hash=SHA1, codeLimit={code_limit}, sigSize={sig_size}")


def verify_binary(bin_path):
    with open(bin_path, "rb") as f:
        data = f.read()

    info = parse_macho_32(data)
    errors = []

    print(f"=== iOS 6.1.3 Mach-O Verification: {bin_path} ===")
    print(f"CPU: cputype=0x{info['cputype']:X}, cpusubtype={info['cpusubtype']}")
    print(f"LC_VERSION_MIN_IPHONEOS: min={info['min_ios']}, sdk={info['sdk']}")

    if info["cputype"] != 0xC or info["cpusubtype"] != 9:
        errors.append(f"Expected armv7 (0xC/9), got 0x{info['cputype']:X}/{info['cpusubtype']}")

    if not info["min_ios"] or info["min_ios"][0] > 6:
        errors.append(f"Minimum iOS version too high for iOS 6.1.3: {info['min_ios']}")

    # Verify dyld symbol bindings do not bind iOS 6 Foundation classes to CFNetwork/CoreFoundation
    bindings = set()
    if info["bind_range"][1] > 0:
        bindings |= parse_bind_opcodes(data, info["bind_range"][0], info["bind_range"][1], info["dylibs"])
    if info["lazy_range"][1] > 0:
        bindings |= parse_bind_opcodes(data, info["lazy_range"][0], info["lazy_range"][1], info["dylibs"])

    print("Linked dylibs:")
    for d in info["dylibs"]:
        print(f"  - {d}")

    for dylib, sym in sorted(bindings):
        if sym in FOUNDATION_ONLY_ON_IOS6 and "/Foundation.framework/" not in dylib:
            errors.append(f"iOS 6 dyld crash risk: {sym} bound to {dylib} instead of Foundation.framework")
        if sym in FORBIDDEN_POST_IOS6_SYMBOLS:
            errors.append(f"iOS 6 dyld crash risk: post-iOS 6 symbol {sym} imported from {dylib}")

    # Verify Code Signature
    if info["cs_cmd_off"] is None:
        errors.append("Missing LC_CODE_SIGNATURE")
    else:
        cs_off = info["cs_dataoff"]
        sb_magic, sb_len, sb_count = struct.unpack_from(">3I", data, cs_off)
        print(f"CodeSignature: off={cs_off}, size={info['cs_datasize']}, magic=0x{sb_magic:X}, blobs={sb_count}")
        if sb_magic != CSMAGIC_EMBEDDED_SIGNATURE:
            errors.append(f"Invalid SuperBlob magic: 0x{sb_magic:X}")
        else:
            ent_blob_bytes = None
            cd_checked = False
            for i in range(sb_count):
                btype, boff = struct.unpack_from(">2I", data, cs_off + 12 + i * 8)
                abs_off = cs_off + boff
                bmagic, blen = struct.unpack_from(">2I", data, abs_off)
                print(f"  Blob[{i}]: type=0x{btype:X}, magic=0x{bmagic:X}, len={blen}")
                if bmagic == 0xFADE7172:
                    errors.append("DER entitlements (0xFADE7172) present — incompatible with iOS 6")
                if btype == 0x1000:
                    errors.append("Alternate SHA-256 CodeDirectory (0x1000) present — not needed/unsafe on iOS 6")
                if bmagic == CSMAGIC_EMBEDDED_ENTITLEMENTS:
                    ent_blob_bytes = data[abs_off : abs_off + blen]
                    ent_text = ent_blob_bytes[8:].decode("utf-8", errors="replace")
                    if "no-container" in ent_text:
                        errors.append("Unexpected private no-container entitlement present")

            for i in range(sb_count):
                btype, boff = struct.unpack_from(">2I", data, cs_off + 12 + i * 8)
                abs_off = cs_off + boff
                bmagic, blen = struct.unpack_from(">2I", data, abs_off)
                if bmagic == CSMAGIC_CODEDIRECTORY:
                    cd_checked = True
                    (_, _, ver, flags, hash_off, ident_off, n_special, n_code,
                     code_limit, hash_size, hash_type, _, page_shift, _) = struct.unpack_from(">9I4BI", data, abs_off)
                    ident_end = data.index(0, abs_off + ident_off)
                    ident = data[abs_off + ident_off : ident_end].decode("utf-8", errors="replace")
                    print(f"  CodeDirectory: ver=0x{ver:X}, flags=0x{flags:X}, hashType={hash_type}, "
                          f"nSpecial={n_special}, nCode={n_code}, codeLimit={code_limit}, pageSize=2^{page_shift}, ident={ident}")
                    if ver > 0x20100:
                        errors.append(f"CodeDirectory version 0x{ver:X} > 0x20100 (unsupported on iOS 6.1.3)")
                    if hash_type != CS_HASHTYPE_SHA1 or hash_size != 20:
                        errors.append(f"Expected SHA-1 (type=1, size=20), got type={hash_type}, size={hash_size}")
                    if n_special > 5:
                        errors.append(f"nSpecialSlots={n_special} > 5")
                    # Verify every single page hash
                    psize = 1 << page_shift
                    for p in range(n_code):
                        s = p * psize
                        e = min(s + psize, code_limit)
                        expected = hashlib.sha1(data[s:e]).digest()
                        stored = data[abs_off + hash_off + p * 20 : abs_off + hash_off + (p + 1) * 20]
                        if expected != stored:
                            errors.append(f"SHA-1 mismatch on page {p}")
                            break
                    # Verify entitlements slot -5 if present
                    if n_special >= 5 and ent_blob_bytes is not None:
                        expected_ent = hashlib.sha1(ent_blob_bytes).digest()
                        slot5_off = abs_off + hash_off - 5 * 20
                        stored_ent = data[slot5_off : slot5_off + 20]
                        if expected_ent != stored_ent:
                            errors.append("SHA-1 mismatch on entitlements special slot -5")
            if not cd_checked:
                errors.append("No CodeDirectory blob found")

    if errors:
        print("\nVERIFICATION FAILED:")
        for e in errors:
            print(f"  [FAIL] {e}")
        sys.exit(1)
    else:
        print("\n[OK] Binary passed ALL iOS 6.1.3 architecture, dyld binding, and code signature checks!")


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--verify":
        verify_binary(sys.argv[2])
    elif len(sys.argv) in (3, 4):
        sign_binary(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) == 4 else None)
    else:
        print("Usage:")
        print("  sign_ios6.py <binary> <bundle_id> [entitlements.plist]")
        print("  sign_ios6.py --verify <binary>")
        sys.exit(2)
