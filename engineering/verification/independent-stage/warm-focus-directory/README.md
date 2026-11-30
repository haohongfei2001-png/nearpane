# Warm selection witness timing

The nine successful warm singleton selections from engineering run 46526952720 spent a median 1,083.582 ms in 12 complete witnesses. Each selection read 21 directories and observed 36 original receivers. The first SHOW request reached the worker transport after 405.497 ms. Three witnesses before that request occupied 252.416 ms. The external controller first saw a window change after 460.440 ms, the target fully usable after 1,355.480 ms, and two complete physical confirmations after 1,428.730 ms. The original Host task finished after 1,716.832 ms. The run later failed its system lifecycle checks.

| Run and selection | Count | Witnesses / directories / receivers | Witness ms | Worker request ms | Ordinary focus ms | Other elapsed ms | Second post-focus opening ms |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 5e986c3e singleton | 9 | 12 / 21 / 36 | 1083.582 | 333.071 | 167.816 | 188.224 | 29.212 |
| 13c6672e singleton | 3 | 15 / 26 / 45 | 897.205 | 409.531 | 45.100 | 137.913 | 21.902 |
| 13c6672e pair | 3 | 15 / 26 / 45 | 688.589 | 414.540 | 38.211 | 104.211 | 18.759 |
| 13c6672e other member | 3 | 7 / 14 / 21 | 424.626 | 108.251 | 170.404 | 116.462 | 17.609 |
| 13c6672e original member | 3 | 7 / 14 / 21 | 470.424 | 128.265 | 126.058 | 121.194 | 16.767 |

Each column is the median of the per-selection sums. The intervals for whole witnesses, original worker requests, ordinary focus, and remaining time partition each input-to-task interval. Their separate medians need not add to the median of the total. The opening and closing directory columns in the JSON include the surrounding validation and scheduling. Single-use opening reuse can remove only the eligible directory work. The previous scoped opening time is an upper bound on that component, and no post-change end-to-end measurements are available. Neither source supplied a correlated presented feedback frame.

The first three witnesses for the warm singleton span distinct navigation, worker-health and dispatch preflights. In all 21 selections the two whole-window reads immediately following the confirmed ordinary FOCUS returned the same original PID and window. Their trace boundaries contain only the first read's reservation ending and a fresh witness reservation being acquired and drained. The 5e986c3e median gap between them was 2.457 ms. This is the interval addressed by sharing the first closing directory once in the two post-FOCUS reads. Both physical receiver passes, global focus, closing inventories, and WAL validation still run.

Run `python3 recompute.py` from this directory to reproduce [timing.json](timing.json). It reads the [46526952720 archive](../product-lifecycle-46526952720/raw-evidence.zip) and [46506178237 originals](../mixed-selection-46506178237/manifest.json), matches the unique accepted and finished job, requires three distinct completed original receivers per witness, and checks the event order between the post-focus proofs. The sources cover different engineering revisions and scenarios. These numbers do not establish an A/B speedup or physical hardware qualification.
