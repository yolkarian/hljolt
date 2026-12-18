# Benchmarks

Numbers are from a Ryzen 7 7840HS (8 cores, 16 threads) on Linux with the HashLink JIT, unless noted. They are measurements on one machine, not guarantees; run `test/bin/test.hl` to see the numbers on yours.

## CPU

From the research spike this library grew out of (500 dynamic boxes and a 100k-triangle static mesh):

| Measurement | Result |
| --- | --- |
| `step`, 1 thread | 0.71 ms |
| `step`, thread pool (15 workers) | 0.15 ms |
| raycast | 0.1–0.4 µs per ray |
| `CharacterVirtual` update | ~2 µs |
| Jolt memory | 14.6 MB (peak 32 MB while building the mesh) |

In the spike the floor triangles were wound clockwise, so 200 of the 500 boxes fell through the floor and the step numbers above are lower than for a full pile.

`test/Main.hx` uses a correctly wound floor, so all 500 boxes pile up on the floor and the prisms. On the same machine it measures:

| Measurement | Result |
| --- | --- |
| `step`, 1 thread | ~8.5 ms (433 boxes still active after 5.5 s) |
| `step`, thread pool | ~1.2 ms |
| raycast on the 100k-triangle mesh | 0.4–0.6 µs |
| raycast in a simple scene | 0.14 µs |
| character update | ~2 µs |
| building the 100k-triangle mesh shape | ~35 ms |

## GPU strands

NVIDIA RTX 5070 Ti Laptop GPU, Linux, standalone context. The 640-vertex curtain of `gpu.hl` (32 strands of 20 vertices), measured as update + execute + wait per frame:

| Solver iterations per second | Time per frame |
| --- | --- |
| 360 (Jolt default) | 0.13 ms |
| 1440 | 0.42 ms |

In a real frame the CPU does not wait: `execute` only submits, and Heaps renders after it on the same queue.
