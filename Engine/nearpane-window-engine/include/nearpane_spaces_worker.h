#ifndef NEARPANE_SPACES_WORKER_H
#define NEARPANE_SPACES_WORKER_H
#include "nearpane_window_engine.h"

/* Read-only Host admission. A positive result alone cannot dispatch any operation. */
int32_t np_spaces_single_minimized_owner(uint32_t window,int32_t pid,uint64_t birth,uint64_t home);

/* An already journaled prior held peer may be supplied. This is only a read. */
int32_t np_spaces_enrolled_minimized_owner(uint32_t window,int32_t pid,uint64_t birth,uint64_t home,
    NPRect frame,uint32_t peer,uint64_t parking,NPRect peerFrame);

/* Anonymous-pipe IPC for the one session-owning Spaces worker. Requests and
 * receipts preserve the shipping C ABI. There is no window-ID recovery service. */
enum { NP_SW_MAGIC = 0x4e505357, NP_SW_VERSION = 1 };
enum { NP_SW_READY = 0, NP_SW_SUBMIT = 1, NP_SW_POLL = 2, NP_SW_CANCEL = 3,
       NP_SW_REVOKE = 4, NP_SW_CLOSE = 5, NP_SW_SUBMIT_MINIMIZED_SIBLING = 6 };
typedef struct {
    uint32_t magic, version, operation, size;
    uint64_t serial, ticket;
    NPRequest request;
} NPSpacesWorkerRequest;
typedef struct { NPSpacesWorkerRequest command; NPRequest sibling; uint32_t hid[5]; } NPSpacesSiblingWorkerRequest;
typedef struct {
    uint32_t magic, version, operation, size;
    uint64_t serial, ticket, epoch;
    uint32_t transport, reserved;
    NPReceipt receipt;
} NPSpacesWorkerReply;

typedef struct { uint32_t kind; int32_t pid; uint64_t birth; uint32_t number, reserved; } NPMinimizedHandoffEndpoint;
uint32_t np_engine_submit_minimized_with_original_input(uint64_t handle, const NPRequest *original,
    const uint32_t hid[5], uint64_t *ticket);
uint32_t np_engine_submit_minimized_with_held_peer(uint64_t handle, const NPRequest *original, const NPRequest *peer, const uint32_t hid[5], uint64_t *ticket);
uint32_t np_engine_poll_minimized_handoff(uint64_t handle, uint64_t ticket, const NPRequest *original,
    NPReceipt *receipt, NPMinimizedHandoffEndpoint *endpoint);

static inline int np_spaces_worker_packet_valid(const NPSpacesWorkerRequest *p) {
    if (!p || p->magic != NP_SW_MAGIC || p->version != NP_SW_VERSION ||
        p->size != (p->operation == NP_SW_SUBMIT_MINIMIZED_SIBLING ? sizeof(NPSpacesSiblingWorkerRequest) : sizeof(*p)) ||
        p->operation < NP_SW_SUBMIT || p->operation > NP_SW_SUBMIT_MINIMIZED_SIBLING) return 0;
    if (p->operation == NP_SW_REVOKE || p->operation == NP_SW_CANCEL)
        return p->serial == 0 && (p->operation != NP_SW_CANCEL || p->ticket > 0);
    if (p->serial == 0) return 0;
    if (p->operation == NP_SW_SUBMIT_MINIMIZED_SIBLING && p->request.operation != NP_HIDE_MINIMIZED) return 0;
    if (p->operation == NP_SW_SUBMIT || p->operation == NP_SW_SUBMIT_MINIMIZED_SIBLING)
        return p->ticket == 0 && p->request.backend == NP_SPACES &&
            p->request.size == sizeof(NPRequest) && p->request.version == NP_ENGINE_ABI;
    return p->operation != NP_SW_POLL || p->ticket > 0;
}
#endif
