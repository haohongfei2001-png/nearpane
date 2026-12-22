# 03ee9299 — recovered catalogue; two distinct minimize boundaries

[Original run](https://github.com/haohongfei2001-png/nearpane/actions/runs/46298283635).
Both downloaded artifacts match their official size/SHA-256 and pass full ZIP
CRC checks. Original receipts and bounded source-indexed excerpts are preserved.

**FAST: 9/9; FULL: 15/15** actual R4 selections receive double physical confirmation.
Both merge/split paths pass. Yellow routing and external final return still fail;
formal R4 qualification remains FAIL. These independent runs are not a controlled
performance comparison. Exact medians and maxima are in `analysis.json`.

FULL exercises the new catalogue repair: revision83 initially has all six owner
queries unavailable in its opening census. A new whole read starts 1.093 ms after
that failed read ends. Its two censuses independently resolve the owners, accept
19 windows, and report complete catalogue/zero issues. The Host publishes that
new complete result and the selection series continues. No rows are merged and
the historical failed attempt remains in the trace.

The two yellow failures identify separate real scheduling boundaries:

- FAST completes the previous selection about624 ms before AXMini. The original
  notice is captured, then usable height679→680 triggers the old takeover before
  the original object's positive minimized/offscreen confirmation arrives.
  Host released=true and empty WAL cover only its two return requirements55/56;
  the external check of original53 still fails. Those results are not equivalent.
- FULL's last HIDE56 returns native success, both post-Witnesses succeed (seq23/24)
  and its HIDE after-image is sealed. The third final Witness fails three ordinary
  front-focus AX reads with -25204. No AXMini notice has arrived. The later usable
  expansion is a separate event. All primitive after-images remain in the original
  WAL; Host and external final return are both false.

All three original workers in each lane separately reach closed/owned0/drained/
destroyed. Their process cleanup does not establish the missing window's visible
return. Guardian and later lifecycle acceptance are not reached. Source tests:
449 Swift cases (448 pass, one skip), 191 Rust pass. Later patches do not upgrade
this run or turn its trace-only failure attribution into a product PASS.
