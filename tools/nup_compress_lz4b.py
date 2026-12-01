#!/usr/bin/env python3
"""
Repack an uncompressed (or mixed raw/LZ4B) NUP v1 container into a streaming
block-compressed LZ4B (codec = 2, 64 KiB LZ4-HC blocks) NUP v1 container.

Features:
- Streaming I/O (< 64 MiB RAM even on 80+ GiB containers).
- Multi-threaded LZ4-HC block compression (GIL-free in C via python-lz4).
- Automatically keeps ExeFS files, small files (< 128 KiB), and incompressible
  files (saving < 5%) as raw codec = 0.
- Preserves all packages, DLCs, directory trees, string pools, TLV metadata
  blocks, and extent deduplication across packages.
- Emits NUP v1 superblock/TOC layout per SPEC.md (TOC at 0x80, 16-byte aligned
  blob_offset at 0x38, file_size at 0x40).
- Verifies every single file's SHA-256 against the TOC (--verify).
"""
import argparse
import concurrent.futures
import hashlib
import os
import struct
import sys
import time
import lz4.block

NUP_HEADER_SIZE = 0x80
BLOCK_SHIFT = 16
BLOCK_SIZE = 1 << BLOCK_SHIFT  # 65536


def align16(v: int) -> int:
    return (v + 15) & ~15


def collect_dir_files(dirs_bytes: bytes, children_bytes: bytes, ndirs: int, start_dir: int) -> set[int]:
    """Return set of file indices (0..nfiles-1) reachable under directory `start_dir`."""
    out = set()
    if start_dir == 0xFFFFFFFF or start_dir >= ndirs:
        return out
    stack = [start_dir]
    visited = set()
    while stack:
        d = stack.pop()
        if d in visited or d >= ndirs:
            continue
        visited.add(d)
        _, _, first, count = struct.unpack_from("<IIII", dirs_bytes, d * 0x18)
        for i in range(count):
            node = struct.unpack_from("<I", children_bytes, (first + i) * 4)[0]
            if node < ndirs:
                stack.append(node)
            else:
                out.add(node - ndirs)
    return out


def parse_nup(f):
    f.seek(0)
    sb = f.read(NUP_HEADER_SIZE)
    if len(sb) != NUP_HEADER_SIZE or sb[:4] != b"NUP\x01":
        raise ValueError("Not a NUP v1 container")
    header_size, header_version = struct.unpack_from("<HH", sb, 0x04)
    toc_off, toc_size = struct.unpack_from("<QQ", sb, 0x08)
    toc_hash = sb[0x18:0x38]
    blob_off, total_size = struct.unpack_from("<QQ", sb, 0x38)
    npackages = struct.unpack_from("<I", sb, 0x48)[0]

    f.seek(toc_off)
    toc = f.read(toc_size)
    if len(toc) != toc_size or toc[:4] != b"TOC\x01":
        raise ValueError("Invalid TOC v1 header")
    if hashlib.sha256(toc).digest() != toc_hash:
        print("WARNING: source TOC hash mismatch (continuing anyway)", file=sys.stderr)

    toc_npkg = struct.unpack_from("<I", toc, 0x04)[0]
    ndirs, nfiles, pool_at, pool_size = struct.unpack_from("<QQQQ", toc, 0x08)
    if toc_npkg != npackages:
        raise ValueError(f"Package count mismatch: superblock={npackages}, TOC={toc_npkg}")

    pkgs_off = 0x30
    dirs_off = pkgs_off + npackages * 0x40
    files_off = dirs_off + ndirs * 0x18
    children_off = files_off + nfiles * 0x50

    pkgs = []
    for k in range(npackages):
        p = toc[pkgs_off + k * 0x40 : pkgs_off + (k + 1) * 0x40]
        title_id = struct.unpack_from("<Q", p, 0x00)[0]
        root, exefs, romfs, version = struct.unpack_from("<IIII", p, 0x08)
        kind = p[0x18]
        meta_at = struct.unpack_from("<Q", p, 0x20)[0]
        meta_size = struct.unpack_from("<I", p, 0x28)[0]
        pkgs.append({
            "raw": bytearray(p),
            "title_id": title_id,
            "root": root,
            "exefs": exefs,
            "romfs": romfs,
            "version": version,
            "kind": kind,
            "meta_at": meta_at,
            "meta_size": meta_size,
        })

    dirs_bytes = toc[dirs_off:files_off]
    files_bytes = toc[files_off:children_off]
    children_bytes = toc[children_off:pool_at]
    pool_bytes = toc[pool_at : pool_at + pool_size]

    files = []
    for k in range(nfiles):
        e = files_bytes[k * 0x50 : (k + 1) * 0x50]
        name_off, name_len = struct.unpack_from("<II", e, 0x00)
        size, at, kept = struct.unpack_from("<QQQ", e, 0x08)
        fhash = e[0x20:0x40]
        codec = e[0x40]
        name = pool_bytes[name_off : name_off + name_len].decode("utf-8", errors="replace")
        files.append({
            "raw": bytearray(e),
            "name_off": name_off,
            "name_len": name_len,
            "name": name,
            "size": size,
            "at": at,
            "kept": kept,
            "hash": fhash,
            "codec": codec,
        })

    return {
        "sb": bytearray(sb),
        "header_size": header_size,
        "header_version": header_version,
        "toc_off": toc_off,
        "toc_size": toc_size,
        "blob_off": blob_off,
        "total_size": total_size,
        "toc_hdr": bytearray(toc[:0x30]),
        "pkgs": pkgs,
        "ndirs": ndirs,
        "nfiles": nfiles,
        "dirs_bytes": dirs_bytes,
        "files": files,
        "children_bytes": children_bytes,
        "pool_bytes": pool_bytes,
    }


def compress_block(blk: bytes, level: int) -> bytes:
    comp = lz4.block.compress(blk, mode="high_compression", compression=level, store_size=False)
    return comp if len(comp) < len(blk) else blk


def copy_raw(fin, src_at: int, size: int, fout) -> bytes:
    h = hashlib.sha256()
    fin.seek(src_at)
    left = size
    buf_sz = 4 << 20
    while left > 0:
        chunk = fin.read(min(buf_sz, left))
        if not chunk:
            raise IOError("Unexpected EOF while reading source file")
        h.update(chunk)
        fout.write(chunk)
        left -= len(chunk)
    return h.digest()


def compress_file_streaming(
    fin,
    src_at: int,
    size: int,
    fout,
    pool: concurrent.futures.ThreadPoolExecutor,
    level: int,
    min_saving_pct: float,
    batch_blocks: int = 64,
) -> tuple[int, int, bytes]:
    """
    Attempt streaming LZ4B compression of file at `src_at` (`size` bytes) into `fout`.
    Returns (codec, extent_size, uncompressed_sha256).
    Falls back to raw (codec=0) if overall saving < min_saving_pct.
    """
    nblocks = (size + BLOCK_SIZE - 1) >> BLOCK_SHIFT
    table_end = 16 + (nblocks + 1) * 8
    extent_start = fout.tell()

    # Reserve header + offset table
    fout.write(b"\x00" * table_end)

    offsets = [table_end]
    cur = table_end
    h = hashlib.sha256()

    fin.seek(src_at)
    remaining = size
    aborted_incompressible = False
    processed_raw = 0

    while remaining > 0:
        blocks = []
        for _ in range(batch_blocks):
            if remaining <= 0:
                break
            take = min(BLOCK_SIZE, remaining)
            blk = fin.read(take)
            if len(blk) != take:
                raise IOError("Unexpected EOF during LZ4B compression")
            h.update(blk)
            blocks.append(blk)
            remaining -= take
            processed_raw += take

        if len(blocks) == 1:
            packed_list = [compress_block(blocks[0], level)]
        else:
            packed_list = list(pool.map(lambda b: compress_block(b, level), blocks))

        for p in packed_list:
            fout.write(p)
            cur += len(p)
            offsets.append(cur)

        # Early bailout on large incompressible files (e.g. compressed audio/video):
        # if after >= 8 MiB compressed data is >= 97% of raw, abort early and copy raw.
        if processed_raw >= (8 << 20) and remaining >= (4 << 20):
            if (cur - table_end) >= int(processed_raw * 0.97):
                aborted_incompressible = True
                break

    if aborted_incompressible or cur > int(size * (1.0 - min_saving_pct / 100.0)):
        fout.seek(extent_start)
        fout.truncate(extent_start)
        digest = copy_raw(fin, src_at, size, fout)
        return 0, size, digest

    assert len(offsets) == nblocks + 1
    extent_end = fout.tell()
    assert extent_end == extent_start + cur

    # Patch LZ4B header + offset table at extent_start
    fout.seek(extent_start)
    fout.write(struct.pack("<4sIII", b"LZ4B", BLOCK_SHIFT, nblocks, 0))
    fout.write(struct.pack(f"<{nblocks + 1}Q", *offsets))
    fout.seek(extent_end)
    return 2, cur, h.digest()


def compress_nup(src_path: str, dst_path: str, level: int, min_size: int, min_saving: float, workers: int):
    t0 = time.time()
    print(f"Source : {src_path}")
    print(f"Output : {dst_path}")
    print(f"Config : LZ4B 64 KiB, LZ4-HC level={level}, min_size={min_size}, min_saving={min_saving}%, workers={workers}")

    with open(src_path, "rb") as fin:
        info = parse_nup(fin)
        pkgs = info["pkgs"]
        files = info["files"]
        ndirs = info["ndirs"]
        nfiles = info["nfiles"]
        toc_size = info["toc_size"]
        blob_offset = align16(NUP_HEADER_SIZE + toc_size)

        exefs_files = set()
        for p in pkgs:
            exefs_files |= collect_dir_files(info["dirs_bytes"], info["children_bytes"], ndirs, p["exefs"])

        total_unpacked = sum(f["size"] for f in files)
        print(f"Loaded : {len(pkgs)} package(s), {ndirs} dir(s), {nfiles} file(s) ({len(exefs_files)} ExeFS), "
              f"{total_unpacked / (1 << 30):.2f} GiB data")

        os.makedirs(os.path.dirname(os.path.abspath(dst_path)), exist_ok=True)
        with open(dst_path, "wb") as fout, concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
            # Reserve superblock (0x80) + TOC at 0x80 + alignment padding up to blob_offset
            fout.write(b"\x00" * blob_offset)

            # Write package metadata blocks first (16-byte aligned, inside blob region)
            for idx, p in enumerate(pkgs):
                if p["meta_size"] > 0:
                    pos = align16(fout.tell())
                    if pos > fout.tell():
                        fout.write(b"\x00" * (pos - fout.tell()))
                    fin.seek(p["meta_at"])
                    meta = fin.read(p["meta_size"])
                    if len(meta) != p["meta_size"]:
                        raise IOError(f"Short read on package {idx} metadata")
                    fout.write(meta)
                    struct.pack_into("<Q", p["raw"], 0x20, pos)

            # Process all files (preserving extent deduplication across base/update/DLC packages)
            done_raw = 0
            lz4b_count = 0
            lz4b_raw_bytes = 0
            lz4b_packed_bytes = 0
            raw_count = 0
            raw_bytes = 0
            dedup_hits = 0
            written_extents: dict[tuple[int, int, int], tuple[int, int, int, bytes]] = {}
            last_report = time.time()

            for idx, fe in enumerate(files):
                if fe["codec"] not in (0, 2):
                    raise ValueError(
                        f"File #{idx} ({fe['name']}) has codec={fe['codec']}; expected codec=0 or codec=2 source NUP"
                    )

                sz = fe["size"]
                src_key = (fe["at"], fe["kept"], fe["codec"])
                is_exefs = idx in exefs_files

                # Reuse already-written extent if source deduplicated it (never share compressed extent with ExeFS)
                reused = None
                if sz > 0 and src_key in written_extents:
                    cand = written_extents[src_key]
                    if not is_exefs or cand[1] == 0:
                        reused = cand

                if reused is not None:
                    pos, codec, kept, digest = reused
                    if digest != fe["hash"]:
                        raise ValueError(f"Source SHA-256 mismatch on deduplicated file #{idx} ({fe['name']})!")
                    dedup_hits += 1
                else:
                    pos = align16(fout.tell())
                    if pos > fout.tell():
                        fout.write(b"\x00" * (pos - fout.tell()))

                    if sz == 0:
                        codec, kept, digest = 0, 0, hashlib.sha256(b"").digest()
                    elif fe["codec"] == 2:
                        # Already LZ4B-compressed: copy extent verbatim
                        copy_raw(fin, fe["at"], fe["kept"], fout)
                        codec, kept, digest = 2, fe["kept"], fe["hash"]
                    elif is_exefs or sz < min_size:
                        digest = copy_raw(fin, fe["at"], sz, fout)
                        codec, kept = 0, sz
                    else:
                        codec, kept, digest = compress_file_streaming(
                            fin, fe["at"], sz, fout, pool, level, min_saving
                        )

                    if digest != fe["hash"]:
                        raise ValueError(f"Source SHA-256 mismatch on file #{idx} ({fe['name']})!")

                    if sz > 0:
                        written_extents[src_key] = (pos, codec, kept, digest)

                    if codec == 2:
                        lz4b_count += 1
                        lz4b_raw_bytes += sz
                        lz4b_packed_bytes += kept
                    else:
                        raw_count += 1
                        raw_bytes += sz

                struct.pack_into("<QQQ", fe["raw"], 0x08, sz, pos if kept > 0 else 0, kept)
                fe["raw"][0x20:0x40] = digest
                fe["raw"][0x40] = codec
                fe["raw"][0x41] = 0

                done_raw += sz
                now = time.time()
                if now - last_report >= 2.0 or idx + 1 == nfiles:
                    elapsed = max(0.001, now - t0)
                    pct = (done_raw * 100.0 / total_unpacked) if total_unpacked else 100.0
                    cur_out = fout.tell()
                    ratio = (cur_out * 100.0 / done_raw) if done_raw else 100.0
                    speed = (done_raw / (1 << 20)) / elapsed
                    print(f"  [{idx + 1}/{nfiles}] {pct:5.1f}%  in={done_raw / (1 << 30):.2f} GiB  "
                          f"out={cur_out / (1 << 30):.2f} GiB ({ratio:.1f}%)  dedup={dedup_hits}  {speed:.0f} MiB/s",
                          flush=True)
                    last_report = now

            total_out = fout.tell()

            # Assemble TOC and write it at 0x80 (per NUP v1 SPEC.md §2)
            toc_parts = [bytes(info["toc_hdr"])]
            for p in pkgs:
                toc_parts.append(bytes(p["raw"]))
            toc_parts.append(info["dirs_bytes"])
            for fe in files:
                toc_parts.append(bytes(fe["raw"]))
            toc_parts.append(info["children_bytes"])
            toc_parts.append(info["pool_bytes"])
            toc_bytes = b"".join(toc_parts)
            assert len(toc_bytes) == toc_size, f"TOC size changed: {len(toc_bytes)} != {toc_size}"
            toc_hash = hashlib.sha256(toc_bytes).digest()

            fout.seek(NUP_HEADER_SIZE)
            fout.write(toc_bytes)

            # Patch superblock at offset 0
            sb = info["sb"]
            sb[0x00:0x04] = b"NUP\x01"
            struct.pack_into("<HH", sb, 0x04, NUP_HEADER_SIZE, 1)
            struct.pack_into("<QQ", sb, 0x08, NUP_HEADER_SIZE, len(toc_bytes))
            sb[0x18:0x38] = toc_hash
            struct.pack_into("<QQ", sb, 0x38, blob_offset, total_out)
            fout.seek(0)
            fout.write(sb)

    dt = time.time() - t0
    src_sz = os.path.getsize(src_path)
    dst_sz = os.path.getsize(dst_path)
    print(f"\nDONE in {dt:.1f}s!")
    print(f"  Source size : {src_sz:,} bytes ({src_sz / (1 << 30):.3f} GiB)")
    print(f"  Output size : {dst_sz:,} bytes ({dst_sz / (1 << 30):.3f} GiB)  [{dst_sz * 100.0 / src_sz:.1f}%]")
    print(f"  Saved       : {(src_sz - dst_sz) / (1 << 30):.3f} GiB")
    print(f"  LZ4B files  : {lz4b_count} ({lz4b_raw_bytes / (1 << 30):.3f} -> {lz4b_packed_bytes / (1 << 30):.3f} GiB)")
    print(f"  Raw files   : {raw_count} ({raw_bytes / (1 << 30):.3f} GiB)")


def verify_nup(nup_path: str):
    t0 = time.time()
    print(f"Verifying NUP: {nup_path}")
    file_size = os.path.getsize(nup_path)
    with open(nup_path, "rb") as f:
        sb = f.read(NUP_HEADER_SIZE)
        assert len(sb) == NUP_HEADER_SIZE and sb[:4] == b"NUP\x01", "Bad superblock"
        header_size, header_version = struct.unpack_from("<HH", sb, 0x04)
        toc_off, toc_size = struct.unpack_from("<QQ", sb, 0x08)
        toc_hash = sb[0x18:0x38]
        blob_off, total_size = struct.unpack_from("<QQ", sb, 0x38)
        assert header_size == NUP_HEADER_SIZE and header_version == 1, "Bad superblock version/size"
        assert total_size == file_size, f"Size mismatch: header={total_size}, disk={file_size}"
        assert toc_off + toc_size <= file_size, "TOC extends past EOF"
        if toc_off == NUP_HEADER_SIZE:
            assert (blob_off % 16) == 0 and blob_off >= toc_off + toc_size, "Bad blob_offset"

        f.seek(toc_off)
        toc = f.read(toc_size)
        assert hashlib.sha256(toc).digest() == toc_hash, "TOC SHA-256 mismatch!"

        info = parse_nup(f)
        files = info["files"]
        lz4b_ok = 0
        raw_ok = 0
        total_bytes = 0
        verified_extents: dict[tuple[int, int, int, int], bytes] = {}

        for idx, fe in enumerate(files):
            sz = fe["size"]
            at = fe["at"]
            kept = fe["kept"]
            codec = fe["codec"]
            if sz == 0:
                assert at == 0 and kept == 0 and codec == 0, f"Zero-length file #{idx} has non-zero extent"
            else:
                assert (at % 16) == 0 and at + kept <= file_size, f"Bad extent bounds/alignment on file #{idx}"
            key = (at, kept, codec, sz)
            if sz > 0 and key in verified_extents:
                assert verified_extents[key] == fe["hash"], f"SHA-256 mismatch on dedup file #{idx} ({fe['name']})!"
                total_bytes += sz
                continue
            h = hashlib.sha256()
            if codec == 0:
                assert kept == sz, f"Raw file #{idx} kept!=size"
                f.seek(at)
                left = sz
                while left > 0:
                    c = f.read(min(4 << 20, left))
                    assert len(c) > 0
                    h.update(c)
                    left -= len(c)
                raw_ok += 1
            elif codec == 2:
                f.seek(at)
                hdr = f.read(16)
                magic, shift, nblocks, flags = struct.unpack("<4sIII", hdr)
                assert magic == b"LZ4B" and flags == 0 and 12 <= shift <= 16
                bsize = 1 << shift
                expected_blocks = (sz + bsize - 1) >> shift
                assert nblocks == expected_blocks
                tbl_bytes = f.read((nblocks + 1) * 8)
                offsets = struct.unpack(f"<{nblocks + 1}Q", tbl_bytes)
                table_end = 16 + (nblocks + 1) * 8
                assert offsets[0] == table_end and offsets[nblocks] == kept
                got = 0
                for b in range(nblocks):
                    blk_off = offsets[b]
                    blk_len = offsets[b + 1] - blk_off
                    raw_len = min(bsize, sz - got)
                    assert 0 < blk_len <= raw_len
                    blk = f.read(blk_len)
                    assert len(blk) == blk_len
                    if blk_len == raw_len:
                        plain = blk
                    else:
                        plain = lz4.block.decompress(blk, uncompressed_size=raw_len)
                        assert len(plain) == raw_len
                    h.update(plain)
                    got += raw_len
                assert got == sz
                lz4b_ok += 1
            else:
                raise ValueError(f"Unexpected codec {codec} on file #{idx}")

            digest = h.digest()
            assert digest == fe["hash"], f"SHA-256 mismatch on file #{idx} ({fe['name']})!"
            if sz > 0:
                verified_extents[key] = digest
            total_bytes += sz

    dt = time.time() - t0
    print(f"VERIFIED 100% OK in {dt:.1f}s! ({len(files)} files: {lz4b_ok} LZ4B + {raw_ok} raw, "
          f"{total_bytes / (1 << 30):.3f} GiB unpacked checked, TOC SHA-256 OK)")


def main():
    ap = argparse.ArgumentParser(description="Compress NUP v1 files to LZ4B (codec=2, 64 KiB LZ4-HC blocks)")
    ap.add_argument("src", help="Input .nup file")
    ap.add_argument("dst", nargs="?", help="Output .nup file (omit when using --verify-only)")
    ap.add_argument("--level", type=int, default=9, help="LZ4-HC compression level (1..12, default 9)")
    ap.add_argument("--min-size", type=int, default=131072, help="Min file size to compress (default 128 KiB)")
    ap.add_argument("--min-saving", type=float, default=5.0, help="Min saving percent to keep compressed (default 5.0)")
    ap.add_argument("--workers", type=int, default=max(1, os.cpu_count() or 4), help="Parallel compression threads")
    ap.add_argument("--verify", action="store_true", help="Verify output .nup after packing")
    ap.add_argument("--verify-only", action="store_true", help="Only verify `src` without repacking")
    args = ap.parse_args()

    if args.verify_only:
        verify_nup(args.src)
        return

    if not args.dst:
        ap.error("dst is required unless --verify-only is set")

    compress_nup(args.src, args.dst, args.level, args.min_size, args.min_saving, args.workers)
    if args.verify:
        verify_nup(args.dst)


if __name__ == "__main__":
    main()
