# Prepublish qualification evidence

This directory preserves the separate pre-public-readback qualification decision in `acceptance.json` (`READY_FOR_PUBLIC_READBACK`). It is intentionally distinct from the final `../acceptance/acceptance.json` record (`GO`).

The 49 supporting files previously duplicated in this directory were byte-identical to the corresponding files in `../acceptance/` (same Git Blob SHA). The prepublish decision now references those shared originals using relative paths such as `../acceptance/evidence/...` and `../acceptance/root-qualification-decisions.json`. No evidence bytes, SHA-256 values, qualification results, or source revision were changed.

The shared evidence must not be overwritten independently. If a future prepublish qualification produces different evidence, add a new uniquely named file and update only the relevant decision record.
