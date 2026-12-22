# Exact screen change and original AX notice diagnostics

Base: `c94419df3f8e770ff4def17d8251bd6fc64dcc0b`.
The isolated Mac receipt pins the two modified source files before and after
compilation and the R4 filter: **429 cases, 428 pass, one existing skip,
zero failures/errors**. The pending session-batching increment was removed
from that checkout before testing, so these receipts match this diagnostic
candidate rather than the separate performance experiment.

Both c944 native lanes pass fifteen physical selections and group merge/split,
then an observed topology difference triggers takeover and blocks yellow-button
retirement. The old trace records only readable/unequal, so it cannot establish
which field changed. In FULL the original AXMini is already pending; its
successful physical read arrives after the observer has been stopped.

The screen trace now serializes the **same two authoritative values already
used by the guard**: display IDs, frame, usable area, scale, rotation,
separate-Spaces state and fingerprint. The AXMini path reports existing
rejection boundaries for a removed destination, native Stage ownership,
missing observer, unmatched original receiver or removed desired target.
These records add no system query, identity fallback or changed scheduling
decision. A different or unavailable topology retains the existing takeover.

The next native receipt must identify the actual field difference before a
layout or ownership transition is changed. In particular, the current
evidence does not establish a Dock-only change. A previously revoked event
cannot become valid again merely because a late physical read succeeds.

`ci.xml` is the original complete test receipt; the log excerpt records its
full original hash and explicit source line intervals. No real window
scheduling is performed by this source-validation run.
