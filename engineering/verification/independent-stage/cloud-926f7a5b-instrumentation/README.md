# Same-code diagnostic trace overhead: complete ABBA

[Original run](https://github.com/haohongfei2001-png/nearpane/actions/runs/46303782140).
The downloaded artifact matches its official size/SHA-256 and full ZIP CRC.
One identical complete Release app is used for all four rounds: exact revision,
canonical path, Host/worker/Info hashes, runner/boot and fixture conditions match.
Only the two opt-in trace variables differ. Sampling is disabled throughout.

Diagnostic / production / production / diagnostic each obtains **10/10 real
double physical confirmations**, then the same three-window visible return,
empty WAL, original-worker terminal and fixture cleanup gates. Comparison is
**COMPARABLE** for switching measurement; formal product qualification staysfalse.
Production Host stderr is empty, while its original worker terminal records
remain present and independently checked.

Warm selections (18 per policy): diagnostic median **971.260ms**, production
median **964.700ms**; difference **6.561ms**,0.680%. Production's maximum is
1704.959ms versus diagnostic1193.510ms. Cold medians (only two per policy) are
1523.643ms and1407.965ms. The limited sequence does not eliminate background
load or cache effects. It does not show diagnostic logging to be the dominant
remaining switching cost and is not a source-code performance improvement.

The scenario ends after switching and strict production return. It does not
test yellow minimization, Guardian, main integration or release qualification.
Original product/comparison/runtime/WAL and exact worker lifecycle/terminal
receipts are preserved without editing, with raw/stored hashes in the manifest.
