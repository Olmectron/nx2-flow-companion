# NUP v1 `codec = 2` (`LZ4B`): streaming block-compressed extents

NUP v1's existing `codec = 1` compresses each file as a single Zstandard frame. On a console, reading a small slice of a large `codec = 1` file requires decompressing the entire file into RAM; multi-gigabyte archive files (`> 256 MiB`) therefore either run out of memory in the game loader or have to be stored uncompressed (`codec = 0`).

`codec = 2` (`LZ4B`) uses the `codec = 2` slot reserved for LZ4 in the NUP v1 specification (`SPEC.md §4.1`) to store files as independent fixed-size LZ4 blocks (64 KiB by default). Any byte range in a multi-gigabyte file can be read in O(1) with a fixed ~4.4 MiB cache, zero heap allocations on game threads, and hardware-speed LZ4 decompression.

## Binary layout of a `codec = 2` extent

All integers are little-endian. Offsets inside the offset table are relative to the start of the file's extent in the NUP container.

```text
Offset   Size                   Field
------   --------------------   ---------------------------------------------------
0x00     4                      magic        = "LZ4B" (0x4C 0x5A 0x34 0x42)
0x04     4                      block_shift  = log2(block_size), 12..16 (4 KiB..64 KiB; default 16)
0x08     4                      num_blocks   = ceil(file_size / (1 << block_shift))
0x0C     4                      flags        = 0 (reserved; readers must reject non-zero)
0x10     (num_blocks + 1) * 8   offsets[]    = u64 offsets relative to extent start
...      variable               blocks[]     = concatenated raw or LZ4-compressed blocks
```

### Block rules

For block index `i` in `0 .. num_blocks - 1`:

- `block_size = 1 << block_shift`
- `raw_len = min(block_size, file_size - (i << block_shift))`
- `blk_off = offsets[i]`, `blk_end = offsets[i + 1]`, `blk_len = blk_end - blk_off`
- If `blk_len == raw_len`, the block is stored **uncompressed** (raw bytes — automatic per-block fallback when LZ4 does not shrink the block).
- If `0 < blk_len < raw_len`, the block is a standard **raw LZ4 block** decompressing to exactly `raw_len` bytes.

### Validation rules

- Zero-length files must use `codec = 0`, `extent_size = 0`, `extent_offset = 0` (per NUP v1 SPEC §3.6).
- `12 <= block_shift <= 16`, `flags == 0`, and `num_blocks == ceil(file_size / (1 << block_shift))`.
- `table_end = 16 + (num_blocks + 1) * 8 <= extent_size`.
- `offsets[0] == table_end`, `offsets[num_blocks] == extent_size`, and for every block `table_end <= blk_off < blk_end <= extent_size` with `1 <= blk_len <= raw_len`.
- The TOC file entry's `sha256` covers the **uncompressed** logical file bytes (unchanged from `codec = 0` and `codec = 1`).
- Extent deduplication across packages works identically to `codec = 0` and `codec = 1` because the extent is completely self-describing.

## Loader runtime behavior (`loader/runtime/lz4b.h`)

- **Zero overhead when unused:** If a NUP contains no `codec = 2` files, the loader allocates 0 bytes for the LZ4B cache and every `codec = 0` / `codec = 1` code path is untouched.
- **Fixed memory budget:** When a NUP contains at least one `codec = 2` file, the loader allocates a single contiguous pool of `4,480 KiB` (`~4.38 MiB`) once during `nx2_game_open`:
  - `64 x 64 KiB` (`4,096 KiB`) decompressed block LRU cache (O(1) pointer swap on insert)
  - `1 x 64 KiB` decode staging buffer
  - `256 KiB` packed I/O batch buffer (coalesces contiguous multi-block reads into one SD read and decompresses directly into the caller buffer)
  - `16 x 4 KiB` (`64 KiB`) offset-table page cache (512 `u64` entries per page, covering 32 MiB of file data per page)
  - `32`-entry parsed extent header cache
- **Game-thread safe:** Zero `malloc`/`free` and zero OS mutexes during reads (bounded spinlocks with strict `load_lock -> cache_lock` ordering, and per-slot pin counts so `memcpy` happens outside locks).
- **Menu support:** Pre-launch NUP health inspection (`menu/source/nup_health.cpp`) recognizes `codec = 2` without raising oversized-Zstd warnings and reports LZ4B totals; LayeredFS extraction (`menu/source/extract.cpp`) streams and SHA-256-verifies `codec = 2` files with fixed memory.

## Compressing a NUP on a PC (`tools/nup_compress_lz4b.py`)

Requires Python 3.10+ and `lz4` (`pip install lz4`):

```sh
python3 tools/nup_compress_lz4b.py input.nup output_lz4b.nup --verify
```

Options:

- `--level N` — LZ4-HC compression level (`1..12`, default `9`)
- `--min-size BYTES` — minimum file size to attempt compression (default `131072` = 128 KiB)
- `--min-saving PCT` — keep raw `codec = 0` if total saving is below this percentage (default `5.0`)
- `--workers N` — worker threads for parallel block compression
- `--verify` / `--verify-only` — decompress every extent and verify TOC and per-file SHA-256 hashes

ExeFS files are always kept raw (`codec = 0`) for fast startup, and multi-package extent deduplication is preserved.
