# Directory cost in run 46526952720

The engineering Release at `5e986c3e14778583751a96da838750764d5d1488` produced 582 directory requests. Each Host creation, start and exit joins uniquely to the persistent reader's native timing by session UUID and revision. All 396 metadata-owner, 176 observer and 10 direct requests used that service. The one-shot reader uses a different entry point. This evidence establishes the path per request. It does not count OS process respawns.

| Wall-clock interval per metadata-owner directory | All 396 median ms | All p95 ms | Warm 189 median ms |
| --- | ---: | ---: | ---: |
| Host entry through task creation | 0.246 | 0.796 | 0.253 |
| Task queue | 0.258 | 1.231 | 0.263 |
| Task start to reader await | 0.362 | 1.177 | 0.378 |
| Reader await through service native entry | 0.339 | 0.879 | 0.349 |
| Service native sample, validation and encoding | 21.195 | 33.968 | 21.414 |
| End of native segment through Host decode and resumption | 0.706 | 1.579 | 0.744 |
| Host returned snapshot through producer commit | 1.207 | 2.646 | 1.226 |
| **Complete call through producer commit** | **25.315** | **41.130** | **25.902** |

The nine warm singleton transactions each issued 21 metadata-owner requests. Their combined native intervals accounted for 83.54% of the measured time through producer commit. The opening and closing window censuses together occupied a median 10.212 ms per warm request (48.81% of summed native time). These censuses include WindowServer description and number reads, AppKit all-Space ordering, known and background row resolution, owner policy, process birth and row validation. The two Space boundary reads occupied a median 4.372 ms together, and the current and background AX role passes occupied 2.837 ms. Native clock markers cover both OS calls and local processing within each phase. The trace has no per-system-call timings inside the censuses.

All 189 warm requests had a correlated creator-return event with deferred publication. The median producer-to-creator handoff was 0.140 ms and the deferred publication decision took 0.031 ms. Across all metadata-owner calls 352 creator returns could be joined uniquely. Projection, directory observation and presentation bookkeeping run after the reader has returned; they overlap the final Host interval above. No pixel presentation latency is inferred.

The dominant work samples two time-separated directories, memberships and AX state. The IPC path already reuses its verified child. Reusing opening census values at closing would discard a physical boundary. A local synthetic check used immutable Objective-C CG-shaped rows and verified the retained classification checksum at 24, 64 and 128 records. Replacing just Swift dictionary bridging with NSDictionary access saved approximately 0.02, 0.05 and 0.11 ms per census at those sizes, before accounting for the original string-key shape validation. Actual per-census row counts and bridging time were not logged. There is no measured product improvement from that change and no product change in this report.

Run `python3 recompute.py` to recreate [timing.json](timing.json) from the [retained raw archive](../raw-evidence.zip). Use `--requests /tmp/directory-requests.jsonl` for every request's recorded phase durations. P95 uses nearest rank. Medians of separate intervals need not sum to the median total.
