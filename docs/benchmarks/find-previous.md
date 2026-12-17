# Find Previous: literal search

Run `./tools/zig build bench-find -Doptimize=ReleaseFast` from the repository root.
The benchmark uses the public `Snapshot.find` path, with a 4 MiB document of
`x` bytes and two `target` markers, at the start and 64 bytes before the end.
It moves the search origin back one byte each time. Three warmups precede 41
measurements per case; the driver validates every result outside the timer.

| Case (case-sensitive) | Before median / p95 | After median / p95 |
| --- | ---: | ---: |
| Nearby previous marker | 2,933,793 / 3,245,163 ns | 131 / 151 ns |
| Absent marker | 3,251,473 / 6,907,425 ns | 95,414 / 123,838 ns |

One run on the same x86-64 Linux host, Zig 0.17.1, with the same driver on
`df94d07` and the reverse traversal change. This is a deliberately favorable
fixture: the nearest result is in the last leaf, and most leaves don't contain
the final byte of the missing query. Repetitive partial matches can still require
a full scan. These are not UI timings, a cross-machine comparison, or a claim
about regex performance. The desktop find bar navigates sorted worker results
using binary search; app tests exercise wraparound separately.
