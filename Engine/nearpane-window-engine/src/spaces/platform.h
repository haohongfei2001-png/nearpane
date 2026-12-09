/* Fixed-width private Rust/C boundary. No AppKit or Objective-C reference leaves this file. */
#ifndef NP_SPACES_PLATFORM_H
#define NP_SPACES_PLATFORM_H
#include <stdint.h>
typedef struct { uint8_t display[16], uuid[16]; uint64_t id; int32_t kind; uint32_t current; } NPStageDesktop;
typedef struct { uint32_t number; int32_t pid; uint64_t birth; uint32_t onboard; uint32_t layer_zero; double rect[4]; } NPStageWindow;
int32_t np_stage_symbols(void);
int32_t np_stage_sip_enabled(void);
uint64_t np_stage_hosted_self_birth(void);
int32_t np_stage_owner_return_attach(int diagnostic,const char *nonce,int32_t parent,uint64_t parent_birth,uint64_t worker_birth);
int32_t np_stage_owner_return_pending(void);
int32_t np_stage_owner_return_guarded(void);
/* No application write. Hold the returned original until the same worker
 * observes two original-owner return reads and retires its own durable marker. */
void *np_stage_prepare_owner_return(const void *request,uint64_t ticket,int32_t connection,void *receiver,
                                    const uint32_t hid[5],const void *peer,uint64_t parking,void *peerAX,int32_t *durable);
int32_t np_stage_seal_owner_return(void *handle);
int32_t np_stage_hide_original_owner(void *handle,const void *authority,int32_t (*allowed)(const void *));
void *np_stage_copy_owner_return_focus(void *handle,int32_t *pid,uint64_t *birth,uint32_t *number);
int32_t np_stage_abort_unsent_owner_return(void *handle);
int32_t np_stage_observe_owner_return(void *handle,int32_t releasing);
int32_t np_stage_unhide_original_owner(void *handle,int32_t releasing,const void *authority,int32_t (*allowed)(const void *));
int32_t np_stage_complete_owner_return(void *handle,int32_t prior);
int32_t np_stage_target_build(void);
/* Runtime support for a candidate, not qualification of a particular OS/SIP combination. */
int32_t np_stage_candidate_supported(void);
int32_t np_stage_connection(void);
int32_t np_stage_desktops(int32_t connection, NPStageDesktop *out, uint32_t capacity);
/* Retained-lease return only; current=1 requires independent direct confirmation,
 * while current=0 also covers an unconfirmed native transition. */
int32_t np_stage_return_desktops(int32_t connection, NPStageDesktop *out, uint32_t capacity);
int32_t np_stage_all_spaces(int32_t connection, uint64_t *out, uint32_t capacity);
int32_t np_stage_checked_inventory(int32_t connection, uint64_t *out, uint32_t capacity);
int32_t np_stage_return_inventory(int32_t connection, uint64_t *out, uint32_t capacity);
int32_t np_stage_membership(int32_t connection, uint32_t number, uint64_t *out, uint32_t capacity);
int32_t np_stage_occupants(int32_t connection, uint64_t space, uint64_t *out, uint32_t capacity);
/* Optional read-only diagnostics, not a qualification of a numeric private Space type. */
int32_t np_stage_space_type(int32_t connection, uint64_t space, int32_t *out);
int32_t np_stage_window(uint32_t number, NPStageWindow *out);
/* Read-only, whole WindowServer user-session census. 1 exact singleton,
 * 0 complete but wrong scope, negative unknown. Neither enumerates unmaterialized
 * AppKit windows nor grants any process-wide mutation authority. */
typedef struct { uint32_t opening_count,description_count,closing_count,owner_surfaces,original_present; } NPStageOwnerCensus;
int32_t np_stage_owner_surface_census(uint32_t original,int32_t pid,uint64_t birth,NPStageOwnerCensus *out);
/* A read-only observation of materialized surfaces owned by one process.
 * Zero memberships describe the observable state; they do not identify a
 * private window class, exclude unmaterialized windows or authorize a write. */
enum { NP_STAGE_SURFACE_LIMIT = 64, NP_STAGE_SURFACE_SPACES = 16, NP_STAGE_CATALOG_LIMIT = 128 };
typedef struct {
    uint32_t number, onscreen, visible_across_spaces, sharing, store, onscreen_attribute;
    int32_t layer;
    double rect[4], alpha;
    uint32_t membership_count;
    uint64_t membership[NP_STAGE_SURFACE_SPACES];
} NPStageOwnerSurface;
typedef struct {
    uint32_t surface_count, space_count;
    uint64_t spaces[NP_STAGE_CATALOG_LIMIT];
    NPStageOwnerSurface surfaces[NP_STAGE_SURFACE_LIMIT];
} NPStageOwnerAttachments;
/* 1 complete, negative unknown. On failure no partial census is returned. */
int32_t np_stage_owner_attachments(int32_t connection, uint32_t original, int32_t pid,
                                   uint64_t birth, NPStageOwnerAttachments *out);
/* Only an already adopted Minimized witness may request this read, and only
 * after np_stage_window returned a successful empty description (0, never -1).
 * It proves the original AX frame, not a synthesized CG identity/layer row. */
int32_t np_stage_minimized_surface(void *handle,uint32_t number,int32_t pid,uint64_t birth,
    int32_t connection,uint64_t target,uint64_t other,double rect[4]);
/* Exact CG identity + paired kernel birth only; 1 departed, 0 original, -1 unknown.
 * Does not attest visibility/geometry/AX or replace the complete health witness. */
int32_t np_stage_departed(uint32_t number, int32_t pid, uint64_t birth);
int32_t np_stage_create(int32_t connection, uint64_t *created);
int32_t np_stage_destroy(int32_t connection, uint64_t space);
int32_t np_stage_move(int32_t connection, uint32_t route, uint32_t number, uint64_t space, uint32_t mask);
void *np_stage_bind(uint32_t number, int32_t pid, uint64_t birth);
int32_t np_stage_check_bound(void *handle,uint32_t number,int32_t pid,uint64_t birth,uint32_t on_screen);
int32_t np_stage_check_bound_minimized(void *handle,uint32_t number,int32_t pid,uint64_t birth,uint32_t on_screen);
// Read-only status: 1 is a complete original binding, -25204 is only absent AX
// transport evidence from the original receiver. Neither an error nor an unknown
// bystander's list identity substitutes for a complete original-window read.
int32_t np_stage_check_bound_status(void *handle,uint32_t number,int32_t pid,uint64_t birth,uint32_t on_screen,uint32_t allow_minimized);
// Only for a retained original standard window established by a visible readback.
int32_t np_stage_adopt_minimized(void *handle,uint32_t number,int32_t pid,uint64_t birth);
// 0/1 are positive Boolean reads. -25204 preserves AXCannotComplete;
// other missing/invalid observations return -1 and never imply false.
int32_t np_stage_is_minimized(void *handle);
void *np_stage_minimized_focus(uint32_t number,int32_t pid,uint64_t birth);
int32_t np_stage_original_receiver_matches(void *focus,void *ax,uint32_t number,int32_t pid,uint64_t birth);
int32_t np_stage_confirm_minimized_focus(void *focus,uint32_t number,int32_t pid,uint64_t birth);
int32_t np_stage_clear_minimized(void *handle,uint32_t number,int32_t pid,uint64_t birth,void *focus,
    const void *authority,int32_t (*allowed)(const void *));
typedef struct {
    int32_t connection,pid;
    uint64_t birth,home,hidden;
    uint32_t target,receiver;
    double target_rect[4],receiver_rect[4];
    uint32_t hid[5];
} NPStageSiblingScope;
void np_stage_input_counts(uint32_t counts[5]);
int32_t np_stage_sibling_focus(void *focus,void *target,void *sibling,const NPStageSiblingScope *scope);
int32_t np_stage_return_sibling_focus(void *focus,void *target,void *sibling,const NPStageSiblingScope *scope,
    const void *authority,int32_t (*allowed)(const void *));
int32_t np_stage_original_ax_frame(void *handle,double rect[4]);
void np_stage_release(void *handle);
// focus_same remains Boolean. Only a read of the retained original Finder desktop
// can separately report AXRole CannotComplete; that error never grants focus.
typedef struct { uint32_t number; int32_t pid; uint64_t birth; uint32_t opened, registered, absent, focus_same, close_issued; int32_t focus_read_error; uint32_t frontmost_gap_window; } NPStageCanary;
typedef int32_t (*NPStageGuard)(void *);
typedef void (*NPStageFree)(void *);
void *np_stage_launch_token(void);
void *np_stage_launch_candidate_token(void);
int32_t np_stage_launch_call(void *handle,uint32_t op,void *auth,NPStageGuard guard,NPStageFree release,NPStageCanary *out);
#endif
