# hellmew's LZ4B tools

`nup_compress_lz4b.py` and `nup-lz4b.md` are [hellmew](https://github.com/hellmew)'s work, copied here unchanged
from nx2-flow ([pull request #69](https://github.com/Olmectron/nx2-flow/pull/69)): the LZ4B format (NUP v1 codec 2:
files as 64 KiB LZ4 blocks with an offset table, which the game loader reads a piece at a time with a small fixed
cache) and the original repacker. Thank you, hellmew!

The companion's "Compress NUP" page does what the script does, natively (no Python needed), with the same
decisions and defaults; `lib/nup/` is that work. Its one addition: a container that has Zstandard (codec 1) files,
which the script refuses, can be repacked with those files kept as they are.

The script itself needs Python 3.10+ and `lz4` (`pip install lz4`):

```
python3 tools/nup_compress_lz4b.py input.nup output_lz4b.nup --verify
```
