//! Fixed-width bindings to the native calls. The worker never sends the retained AX object across the ABI.
use super::*;
#[cfg(target_os = "macos")]
use std::ffi::c_void;

#[cfg(target_os = "macos")]
mod mac {
    use super::*;
    use std::sync::Arc;
    // C checks this borrowed authority synchronously, immediately before the
    // native write, after AX and WindowServer reads that can consume its budget.
    unsafe extern "C" fn mini_write_allowed<A: Authority>(ctx: *const c_void) -> i32 {
        i32::from(unsafe { &*ctx.cast::<A>() }.active().is_ok())
    }
    // The caller borrows this authority only across one synchronous AX action.
    unsafe extern "C" fn sibling_write_allowed<F: Fn() -> bool>(ctx: *const c_void) -> i32 {
        i32::from(unsafe { &*ctx.cast::<F>() }())
    }
    unsafe extern "C" fn still_allowed(ctx: *mut c_void) -> i32 {
        (!ctx.is_null() && unsafe { &*ctx.cast::<PanelPermit>() }.allowed()) as i32
    }
    unsafe extern "C" fn free_control(ctx: *mut c_void) {
        if !ctx.is_null() {
            drop(unsafe { Box::from_raw(ctx.cast::<PanelPermit>()) });
        }
    }
    #[repr(C)]
    #[derive(Default, Clone, Copy)]
    struct WindowRow {
        number: u32,
        pid: i32,
        birth: u64,
        onboard: u32,
        layer: u32,
        rect: [f64; 4],
    }
    unsafe extern "C" {
        fn np_stage_symbols() -> i32;
        fn np_stage_target_build() -> i32;
        fn np_stage_candidate_supported() -> i32;
        #[cfg(feature = "isolated-fixtures")]
        fn np_stage_hosted_self_birth() -> u64;
        #[cfg(feature = "isolated-fixtures")]
        fn np_is_enrolled_fixture(pid: i32, birth: u64) -> bool;
        fn np_stage_connection() -> i32;
        fn np_stage_desktops(c: i32, out: *mut Desktop, n: u32) -> i32;
        fn np_stage_return_desktops(c: i32, out: *mut Desktop, n: u32) -> i32;
        fn np_stage_checked_inventory(c: i32, out: *mut u64, n: u32) -> i32;
        fn np_stage_return_inventory(c: i32, out: *mut u64, n: u32) -> i32;
        fn np_stage_membership(c: i32, w: u32, out: *mut u64, n: u32) -> i32;
        fn np_stage_occupants(c: i32, s: u64, out: *mut u64, n: u32) -> i32;
        fn np_stage_space_type(c: i32, s: u64, kind: *mut i32) -> i32;
        fn np_stage_window(w: u32, out: *mut WindowRow) -> i32;
        fn np_stage_minimized_surface(witness: *mut c_void, w: u32, pid: i32, birth: u64,
            c: i32, target: u64, other: u64, rect: *mut f64) -> i32;
        fn np_stage_departed(w: u32, pid: i32, birth: u64) -> i32;
        fn np_stage_bind(w: u32, pid: i32, birth: u64) -> *mut c_void;
        fn np_stage_adopt_minimized(witness: *mut c_void, w: u32, pid: i32, birth: u64) -> i32;
        fn np_stage_owner_return_guarded() -> i32;
        fn np_stage_prepare_owner_return(request: *const Request, ticket: u64, c: i32, original: *mut c_void,
                                         hid: *const u32, peer: *const Request, parked: u64, peer_ax: *mut c_void, durable: *mut i32) -> *mut c_void;
        fn np_stage_seal_owner_return(token: *mut c_void) -> i32;
        fn np_stage_hide_original_owner(token: *mut c_void, authority: *const c_void,
            allowed: unsafe extern "C" fn(*const c_void) -> i32) -> i32;
        fn np_stage_copy_owner_return_focus(token: *mut c_void, pid: *mut i32, birth: *mut u64, number: *mut u32) -> *mut c_void;
        fn np_stage_abort_unsent_owner_return(token: *mut c_void) -> i32;
        fn np_stage_unhide_original_owner(token: *mut c_void, releasing: i32, authority: *const c_void,
            allowed: unsafe extern "C" fn(*const c_void) -> i32) -> i32;
        fn np_stage_observe_owner_return(token: *mut c_void, releasing: i32) -> i32;
        fn np_stage_complete_owner_return(token: *mut c_void, first: i32) -> i32;
        fn np_stage_is_minimized(witness: *mut c_void) -> i32;
        fn np_stage_minimized_focus(w: u32, pid: i32, birth: u64) -> *mut c_void;
        fn np_stage_original_receiver_matches(focus: *mut c_void, ax: *mut c_void, number: u32, pid: i32, birth: u64) -> i32;
        fn np_stage_confirm_minimized_focus(focus: *mut c_void, w: u32, pid: i32, birth: u64) -> i32;
        fn np_stage_input_counts(out: *mut u32);
        fn np_stage_sibling_focus(focus: *mut c_void, target: *mut c_void, sibling: *mut c_void, scope: *const SiblingScope) -> i32;
        fn np_stage_return_sibling_focus(focus: *mut c_void, target: *mut c_void, sibling: *mut c_void, scope: *const SiblingScope,
            authority: *const c_void, allowed: unsafe extern "C" fn(*const c_void) -> i32) -> i32;
        fn np_stage_clear_minimized(witness: *mut c_void, w: u32, pid: i32, birth: u64, focus: *mut c_void,
            authority: *const c_void, allowed: unsafe extern "C" fn(*const c_void) -> i32) -> i32;
        fn np_stage_check_bound_status(
            witness: *mut c_void,
            w: u32,
            pid: i32,
            birth: u64,
            on_screen: u32,
            allow_minimized: u32,
        ) -> i32;
        fn np_stage_original_ax_frame(witness: *mut c_void, rect: *mut f64) -> i32;
        fn np_stage_release(witness: *mut c_void);
        fn np_stage_launch_token() -> *mut c_void;
        fn np_stage_launch_candidate_token() -> *mut c_void;
        fn np_stage_launch_call(
            token: *mut c_void,
            op: u32,
            ctx: *mut c_void,
            guard: unsafe extern "C" fn(*mut c_void) -> i32,
            free: unsafe extern "C" fn(*mut c_void),
            row: *mut launch::Panel,
        ) -> i32;
        fn np_stage_create(c: i32, s: *mut u64) -> i32;
        fn np_stage_destroy(c: i32, s: u64) -> i32;
        fn np_stage_move(c: i32, route: u32, w: u32, s: u64, mask: u32) -> i32;
    }
    fn numbers<const N: usize>(read: impl FnOnce(*mut u64, u32) -> i32) -> Check<Rows> {
        let mut data = [0; N];
        let len = usize::try_from(read(data.as_mut_ptr(), N as u32))
            .map_err(|_| unknown(Why::Readback))?;
        let items = data.get(..len).ok_or(unknown(Why::Readback))?;
        let result: Rows = items.iter().copied().collect();
        if result.contains(&0) || result.len() != len {
            return Err(unknown(Why::Readback));
        }
        Ok(result)
    }
    fn delivery(value: i32) -> Delivery {
        match value {
            1 => Delivery::Accepted,
            0 => Delivery::Refused,
            _ => Delivery::Uncertain,
        }
    }
    pub(crate) struct Reference(pub(super) std::ptr::NonNull<c_void>);
    // The opaque reference is held by one WM worker, never accessed concurrently.
    unsafe impl Send for Reference {}
    unsafe impl Sync for Reference {}
    impl Drop for Reference {
        fn drop(&mut self) {
            unsafe { np_stage_release(self.0.as_ptr()) }
        }
    }
    #[derive(Clone)]
    pub(crate) enum Witness {
        Document(Arc<Reference>),
        Minimized(Arc<Reference>),
        Canary(Arc<Reference>),
    }
    fn panel_read(
        token: &Reference,
        op: launch::PanelOp,
        control: Option<PanelPermit>,
    ) -> Check<launch::Panel> {
        let mut result = launch::Panel::default();
        let ptr = control.map_or(std::ptr::null_mut(), |c| Box::into_raw(Box::new(c)).cast());
        let valid = unsafe {
            np_stage_launch_call(
                token.0.as_ptr(),
                op as u32,
                ptr,
                still_allowed,
                free_control,
                &mut result,
            )
        };
        if valid == 1 {
            Ok(result)
        } else {
            Err(unknown(Why::Readback))
        }
    }
    fn decode_surface(w: Window, read: i32, row: WindowRow) -> Check<Seen> {
        if read != 1 {
            if std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_some() {
                eprintln!("{{\"event\":\"spacesWindowObservation\",\"phase\":\"cg-unavailable\",\"window\":{},\"pid\":{},\"read\":{read}}}", w.number, w.pid);
            }
            // Two sequential WindowServer lists can disagree while a move
            // completes. An unavailable sample is not a positive identity
            // replacement. The caller must still obtain both full positive
            // samples of this original witness within the existing deadline.
            return Err(unknown(Why::Readback));
        }
        if row.number != w.number
            || row.pid != w.pid
            || row.birth != w.birth
            || row.layer != 1
            || row.onboard > 1
        {
            if std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_some() {
                eprintln!("{{\"event\":\"spacesWindowObservation\",\"phase\":\"cg-identity\",\"window\":{},\"pid\":{},\"birth\":{},\"observedWindow\":{},\"observedPID\":{},\"observedBirth\":{},\"ordinaryLayer\":{},\"onscreen\":{}}}",
                    w.number,w.pid,w.birth,row.number,row.pid,row.birth,row.layer,row.onboard);
            }
            return Err(unknown(Why::Identity));
        }
        Ok(Seen { visible: row.onboard == 1, rect: row.rect })
    }
    impl System {
        fn checked_surface(&self, w: Window, lease: &Witness, observed: Seen, mut timing: ReadTiming) -> Check<Seen> {
            let on_screen = u32::from(observed.visible);
            timing.stage("ax-binding");
            let binding = match lease {
                Witness::Document(reference) => unsafe {
                    np_stage_check_bound_status(
                        reference.0.as_ptr(),
                        w.number,
                        w.pid,
                        w.birth,
                        on_screen,
                        0,
                    )
                },
                Witness::Minimized(reference) => unsafe {
                    np_stage_check_bound_status(reference.0.as_ptr(), w.number, w.pid, w.birth, on_screen, 1)
                },
                Witness::Canary(token) => {
                    let p = panel_read(token, launch::PanelOp::Identity, None)?;
                    // Focus is a launch-qualification observation, not part of
                    // this exact retained panel's identity. Release must still
                    // restore it after the Host or old foreground has disappeared.
                    let same = p.window() == Some(w) && p.registered == 1;
                    if !same && std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_some() {
                        eprintln!("{{\"event\":\"spacesWindowObservation\",\"phase\":\"panel-identity\",\"window\":{},\"observedWindow\":{},\"observedPID\":{},\"observedBirth\":{},\"registered\":{}}}",
                            w.number,p.number,p.pid,p.birth,p.registered);
                    }
                    i32::from(same)
                }
            };
            timing.stage("fixture-identity");
            let fixture_mismatch = self.fixture.as_ref().is_some_and(|session| {
                w == session.window()
                    && match lease {
                        Witness::Document(reference) | Witness::Minimized(reference) => {
                            !session.same_document(reference.0.as_ptr(), &observed.rect)
                        }
                        Witness::Canary(_) => true,
                    }
            });
            if binding != 1 || fixture_mismatch {
                if std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_some() {
                    eprintln!("{{\"event\":\"spacesWindowObservation\",\"phase\":\"retained-binding\",\"window\":{},\"pid\":{},\"bindingValid\":{},\"bindingStatus\":{},\"onscreen\":{}}}",
                        w.number,w.pid,binding == 1,binding,on_screen);
                }
                let reason = match binding {
                    -25204 if !fixture_mismatch => Why::AXCannotComplete,
                    _ => Why::Identity,
                };
                return Err(unknown(reason));
            }
            timing.completed();
            Ok(observed)
        }
    }
    #[cfg(test)]
    #[test]
    fn yellow_shown_receiver_requires_document_binding_before_native_focus_or_write() {
        // Only opaque reference lifetimes are exercised. No AX window, HID or
        // desktop is read. The type guard must refuse before calling native code.
        unsafe extern "C" {
            fn CFDataCreate(allocator: *const c_void, bytes: *const u8, length: isize) -> *mut c_void;
        }
        fn retained(tag: u8) -> Arc<Reference> {
            let object = unsafe { CFDataCreate(std::ptr::null(), &tag, 1) };
            Arc::new(Reference(std::ptr::NonNull::new(object).unwrap()))
        }
        let original_focus = retained(1);
        let original = Witness::Minimized(retained(2));
        let retained_receiver = retained(3);
        let restored = Witness::Minimized(retained_receiver.clone());
        let scope = SiblingScope { connection: 0, pid: 0, birth: 0, home: 10, hidden: 12,
            target: 52, receiver: 54, target_rect: [0.;4], receiver_rect: [0.;4], hid: [0;5] };
        let system = System::default();
        let candidate = system.restored_document_candidate(&restored);
        assert!(matches!(candidate, Some(Witness::Document(ref r)) if Arc::ptr_eq(r, &retained_receiver)));
        assert!(matches!(system.sibling_focus(&original_focus, &original, &restored, &scope),
            Err(Fault(UNKNOWN, Why::Identity))));
        let unexpected_authority = || panic!("a retained minimized receiver cannot request writer authority");
        assert_eq!(system.return_sibling_focus(&original_focus, &original, &restored, &scope, &unexpected_authority),
            Delivery::Refused);
    }

    impl Platform for System {
        type Witness = Witness;
        type MinimizedFocus = Reference;
        type OwnerReturn = Reference;
        fn owner_return_marker(&self) -> bool { unsafe { np_stage_owner_return_guarded() != 0 } }
        fn prepare_owner_return(&self, r: &Request, ticket: u64, c: i32, original: &Witness, hid: &[u32;5], peer: Option<OwnerReturnPeer<Witness>>) -> Check<(Reference,bool)> {
            let Witness::Minimized(w) = original else { return Err(unknown(Why::Identity)); };
            let mut durable = 0;
            let descriptor;
            let (peer_request, parking, peer_ax) = if let Some(peer) = peer {
                let Window {number,pid,birth}=peer.lease.window;
                let [x,y,width,height]=peer.frame;
                let Witness::Document(ax)=peer.witness else {return Err(unknown(Why::Identity));};
                descriptor = Request {operation:READBACK, group:peer.lease.slot.group, member:peer.lease.member,
                    lifetime:peer.lease.lifetime, window:number, pid, birth, frame:Rect{x,y,width,height}, ..*r};
                (&raw const descriptor,peer.parking,ax.0.as_ptr())
            } else {(std::ptr::null(),0,std::ptr::null_mut())};
            let token = unsafe { np_stage_prepare_owner_return(r,ticket,c,w.0.as_ptr(),hid.as_ptr(),peer_request,parking,peer_ax,&mut durable) };
            std::ptr::NonNull::new(token).map(|p| (Reference(p),durable==1)).ok_or(unknown(Why::RestoreFirst))
        }
        fn seal_owner_return(&self, token:&Reference) -> Check<()> {
            if unsafe { np_stage_seal_owner_return(token.0.as_ptr()) }==1 { Ok(()) } else { Err(unknown(Why::Conflict)) }
        }
        fn hide_original_owner<A: Authority>(&self, token: &Reference, a: &A) -> Check<()> {
            if unsafe { np_stage_hide_original_owner(token.0.as_ptr(), std::ptr::from_ref(a).cast(), mini_write_allowed::<A>) } == 1 { Ok(()) }
            else { Err(unknown(Why::MinimizedFocus)) }
        }
        fn returned_owner_focus(&self, token: &Reference) -> Check<(Reference, MinimizedHandoffEndpoint)> {
            let (mut pid, mut birth, mut number) = (0, 0, 0);
            let raw = unsafe { np_stage_copy_owner_return_focus(token.0.as_ptr(), &mut pid, &mut birth, &mut number) };
            let focus = std::ptr::NonNull::new(raw).map(Reference).ok_or(unknown(Why::MinimizedFocus))?;
            let endpoint = if number == 0 { MinimizedHandoffEndpoint::finder_desktop(pid, birth) }
                else { MinimizedHandoffEndpoint::window(pid, birth, number) };
            Ok((focus, endpoint))
        }
        fn confirm_original_receiver(&self, focus: &Reference, w: Window, witness: &Witness) -> Check<()> {
            let (Witness::Document(ax) | Witness::Minimized(ax)) = witness else { return Err(unknown(Why::Identity)); };
            if unsafe { np_stage_original_receiver_matches(focus.0.as_ptr(), ax.0.as_ptr(), w.number, w.pid, w.birth) } == 1 {
                Ok(())
            } else { Err(unknown(Why::MinimizedFocus)) }
        }
        fn abort_unsent_owner_return(&self, token:&Reference) -> Check<()> {
            if unsafe { np_stage_abort_unsent_owner_return(token.0.as_ptr()) }==1 { Ok(()) } else { Err(unknown(Why::RestoreFirst)) }
        }
        fn observe_owner_return(&self, token: &Reference, purpose: OwnerReturnRead) -> Check<OwnerReturnObservation> {
            OwnerReturnObservation::from_read(unsafe { np_stage_observe_owner_return(token.0.as_ptr(), i32::from(purpose == OwnerReturnRead::Release)) })
        }
        fn unhide_original_owner<A: Authority>(&self, token: &Reference, purpose: OwnerReturnRead, a: &A) -> Check<()> {
            if unsafe { np_stage_unhide_original_owner(token.0.as_ptr(), i32::from(purpose == OwnerReturnRead::Release), std::ptr::from_ref(a).cast(), mini_write_allowed::<A>) } == 1 { Ok(()) }
            else { Err(unknown(Why::RestoreFirst)) }
        }
        fn complete_owner_return(&self, token: &Reference, first: OwnerReturnObservation) -> Check<()> {
            if unsafe { np_stage_complete_owner_return(token.0.as_ptr(),first as i32) } == 1 { Ok(()) }
            else { Err(unknown(Why::RestoreFirst)) }
        }
        fn flags(&self) -> u32 {
            unsafe { np_stage_symbols() as u32 }
        }
        fn target(&self) -> bool {
            if self.candidate { return unsafe { np_stage_candidate_supported() == 1 }; }
            if unsafe { np_stage_target_build() == 1 } {
                return true;
            }
            // The ordinary library has no cross-build execution path. A separately
            // compiled, enrolled, disposable hosted fixture can collect comparison data.
            #[cfg(feature = "isolated-fixtures")]
            {
                let birth = unsafe { np_stage_hosted_self_birth() };
                birth != 0 && unsafe { np_is_enrolled_fixture(std::process::id() as i32, birth) }
            }
            #[cfg(not(feature = "isolated-fixtures"))]
            false
        }
        fn connection(&self) -> Check<i32> {
            let c = unsafe { np_stage_connection() };
            if c > 0 {
                Ok(c)
            } else {
                Err(unknown(Why::Connection))
            }
        }
        fn desktops(&self, c: i32) -> Check<Vec<Desktop>> {
            let mut rows = [Desktop::default(); 512];
            let n = unsafe { np_stage_desktops(c, rows.as_mut_ptr(), rows.len() as u32) };
            if n <= 0 || n as usize > rows.len() {
                return Err(unknown(Why::Topology));
            }
            Ok(rows[..n as usize].to_vec())
        }
        fn return_desktops(&self, c: i32) -> Check<Vec<Desktop>> {
            let mut rows = [Desktop::default(); 512];
            let n = unsafe { np_stage_return_desktops(c, rows.as_mut_ptr(), rows.len() as u32) };
            if n <= 0 || n as usize > rows.len() { return Err(unknown(Why::Topology)); }
            Ok(rows[..n as usize].to_vec())
        }
        fn all(&self, c: i32) -> Check<Vec<u64>> {
            let mut ids = [0; 1024];
            let n = unsafe { np_stage_checked_inventory(c, ids.as_mut_ptr(), ids.len() as u32) };
            let n = usize::try_from(n).map_err(|_| unknown(Why::Topology))?;
            Ok(ids.get(..n).ok_or(unknown(Why::Topology))?.to_vec())
        }
        fn return_inventory(&self, c: i32) -> Check<Vec<u64>> {
            let mut ids = [0; 1024];
            let n = unsafe { np_stage_return_inventory(c, ids.as_mut_ptr(), ids.len() as u32) };
            let n = usize::try_from(n).map_err(|_| unknown(Why::Topology))?;
            Ok(ids.get(..n).ok_or(unknown(Why::Topology))?.to_vec())
        }
        fn members(&self, c: i32, space: u64) -> Check<Rows> {
            numbers::<8192>(|p, n| unsafe { np_stage_occupants(c, space, p, n) })
        }
        fn spaces(&self, c: i32, w: u32) -> Check<Rows> {
            numbers::<128>(|p, n| unsafe { np_stage_membership(c, w, p, n) })
        }
        fn space_type(&self, c: i32, space: u64) -> Option<i32> {
            let mut kind = -1;
            (unsafe { np_stage_space_type(c, space, &mut kind) } == 1).then_some(kind)
        }
        fn bind(&self, w: Window) -> Check<Witness> {
            if let Some(token) = &self.token {
                if self.canary_number == Some(w.number) {
                    let p = panel_read(token, launch::PanelOp::Identity, None)?;
                    if p.window() == Some(w) && p.registered == 1 {
                        return Ok(Witness::Canary(token.clone()));
                    }
                    return Err(unknown(Why::Identity));
                }
            }
            std::ptr::NonNull::new(unsafe { np_stage_bind(w.number, w.pid, w.birth) })
                .map(|reference| Witness::Document(Arc::new(Reference(reference))))
                .ok_or(unknown(Why::MinimizedOrAX))
        }
        fn surface(&self, w: Window) -> Check<Seen> {
            let mut row = WindowRow::default();
            let read = unsafe { np_stage_window(w.number, &mut row) };
            decode_surface(w, read, row)
        }
        fn see(&self, w: Window, lease: &Witness) -> Check<Seen> {
            let timing = ReadTiming::new("see", w, "cg-window");
            self.checked_surface(w, lease, self.surface(w)?, timing)
        }
        fn see_minimized(&self, c: i32, w: Window, lease: &Witness, target: u64, other: u64) -> Check<Seen> {
            let Witness::Minimized(reference) = lease else { return self.see(w, lease); };
            let mut timing = ReadTiming::new("see-minimized", w, "cg-window");
            let mut row = WindowRow::default();
            let read = unsafe { np_stage_window(w.number, &mut row) };
            let observed = if read == 0 {
                // Only a successful empty CG result and this already adopted
                // original witness can enter the paired native minimized proof.
                // A nil/malformed result or a positive foreign identity remains
                // a refusal; ordinary surface reads never use this path.
                timing.stage("original-minimized-surface");
                let mut rect = [0.; 4];
                if unsafe { np_stage_minimized_surface(reference.0.as_ptr(), w.number, w.pid, w.birth,
                    c, target, other, rect.as_mut_ptr()) } != 1 {
                    return Err(unknown(Why::Readback));
                }
                if !rect.iter().all(|value| value.is_finite()) || rect[2] <= 0. || rect[3] <= 0. {
                    return Err(unknown(Why::Identity));
                }
                Seen { visible: false, rect }
            } else { decode_surface(w, read, row)? };
            self.checked_surface(w, lease, observed, timing)
        }
        fn adopt_minimized(&self, w: Window, original: &Witness) -> Check<Witness> {
            let reference = match original {
                Witness::Document(reference) | Witness::Minimized(reference) => reference,
                Witness::Canary(_) => return Err(fail(Why::TrialOwnWindow)),
            };
            if unsafe { np_stage_adopt_minimized(reference.0.as_ptr(), w.number, w.pid, w.birth) } != 1 {
                return Err(unknown(Why::MinimizedOrAX));
            }
            Ok(Witness::Minimized(reference.clone()))
        }
        fn minimized(&self, witness: &Witness) -> Check<bool> {
            let reference = match witness {
                Witness::Canary(_) => return Ok(false),
                Witness::Document(r) | Witness::Minimized(r) => r,
            };
            match unsafe { np_stage_is_minimized(reference.0.as_ptr()) } {
                0 => Ok(false), 1 => Ok(true),
                -25204 => Err(unknown(Why::AXCannotComplete)),
                _ => Err(unknown(Why::MinimizedOrAX)),
            }
        }
        fn minimized_focus(&self, w: Window) -> Check<Reference> {
            std::ptr::NonNull::new(unsafe { np_stage_minimized_focus(w.number, w.pid, w.birth) })
                .map(Reference).ok_or(unknown(Why::MinimizedFocus))
        }
        fn confirm_minimized_focus(&self, w: Window, focus: &Reference) -> Check<()> {
            if unsafe { np_stage_confirm_minimized_focus(focus.0.as_ptr(), w.number, w.pid, w.birth) } == 1 {
                Ok(())
            } else { Err(unknown(Why::MinimizedFocus)) }
        }
        fn physical_input(&self) -> Check<[u32; 5]> {
            let mut counts = [0; 5]; unsafe { np_stage_input_counts(counts.as_mut_ptr()) }; Ok(counts)
        }
        fn sibling_focus(&self, focus: &Reference, target: &Witness, sibling: &Witness, scope: &SiblingScope) -> Check<SiblingFocus> {
            let (Witness::Minimized(target), Witness::Document(receiver)) = (target, sibling) else { return Err(unknown(Why::Identity)); };
            match unsafe { np_stage_sibling_focus(focus.0.as_ptr(), target.0.as_ptr(), receiver.0.as_ptr(), scope) } {
                1 => Ok(SiblingFocus::Receiver),
                2 => Ok(SiblingFocus::MinimizedOriginal),
                _ => Err(unknown(Why::MinimizedFocus)),
            }
        }
        fn return_sibling_focus<F: Fn() -> bool>(&self, focus: &Reference, target: &Witness, sibling: &Witness,
                                              scope: &SiblingScope, allowed: &F) -> Delivery {
            let (Witness::Minimized(target), Witness::Document(receiver)) = (target, sibling) else { return Delivery::Refused; };
            delivery(unsafe { np_stage_return_sibling_focus(focus.0.as_ptr(), target.0.as_ptr(), receiver.0.as_ptr(), scope,
                (allowed as *const F).cast(), sibling_write_allowed::<F>) })
        }
        fn clear_minimized<A: Authority>(&mut self, w: Window, witness: &Witness, focus: &Reference, a: &A) -> Delivery {
            let Witness::Minimized(reference) = witness else { return Delivery::Refused; };
            delivery(unsafe { np_stage_clear_minimized(reference.0.as_ptr(), w.number, w.pid, w.birth, focus.0.as_ptr(),
                std::ptr::from_ref(a).cast(), mini_write_allowed::<A>) })
        }
        fn restored_document_frame(&self, w: &Witness) -> Check<[f64; 4]> {
            let Witness::Document(original) = w else { return Err(unknown(Why::Identity)); };
            let mut frame = [0.; 4];
            match unsafe { np_stage_original_ax_frame(original.0.as_ptr(), frame.as_mut_ptr()) } {
                1 => Ok(frame),
                -25204 => Err(unknown(Why::AXCannotComplete)),
                _ => Err(unknown(Why::Identity)),
            }
        }
        fn restored_document_candidate(&self, w: &Witness) -> Option<Witness> {
            // Clone only the original CF/AX reference. Document checks re-enumerate
            // the owner's full AXWindows list and require a CFEqual standard window.
            if let Witness::Minimized(original) = w { Some(Witness::Document(original.clone())) } else { None }
        }
        fn transparent_canary(&self, w: &Witness) -> bool {
            matches!(w, Witness::Canary(_))
        }
        fn enrolled_transparent_fixture(&self, window: Window) -> bool {
            self.fixture.as_ref().is_some_and(|f| window == f.window())
        }
        fn canary(&mut self, op: launch::PanelOp, a: &impl Authority) -> Check<launch::Panel> {
            if self.token.is_none() && op == launch::PanelOp::Prepare {
                self.token = std::ptr::NonNull::new(unsafe {
                    if self.candidate { np_stage_launch_candidate_token() } else { np_stage_launch_token() }
                })
                    .map(|p| Arc::new(Reference(p)));
            }
            let token = self
                .token
                .as_ref()
                .ok_or(Fault(UNSUPPORTED, Why::Disabled))?;
            let control = if matches!(op, launch::PanelOp::Open | launch::PanelOp::Close) {
                a.active()?;
                Some(a.retained().ok_or(Fault(UNSUPPORTED, Why::Disabled))?)
            } else {
                None
            };
            let action = match op {
                launch::PanelOp::Open => Some(8),
                launch::PanelOp::Close => Some(10),
                _ => None,
            };
            if let (Some(f), Some(event)) = (&self.fixture, action) {
                f.record(event, self.canary_number.unwrap_or(0), 0, 0)?;
            }
            let observed = panel_read(token, op, control);
            if let (Some(f), Some(event)) = (&self.fixture, action) {
                let number = observed
                    .as_ref()
                    .map_or(self.canary_number.unwrap_or(0), |p| p.number);
                f.record(event + 1, number, 0, if observed.is_ok() { 1 } else { -1 })?;
            }
            let read = observed?;
            if read.registered == 1 {
                self.canary_number = Some(read.number);
            } else if read.absent == 1 && read.opened == 1 {
                self.canary_number = None;
            }
            Ok(read)
        }
        fn absent(&self, n: u32) -> Check<bool> {
            let mut r = WindowRow::default();
            match unsafe { np_stage_window(n, &mut r) } {
                0 => Ok(true),
                1 => Ok(false),
                _ => Err(unknown(Why::Readback)),
            }
        }
        fn departed(&self, window: Window) -> Check<bool> {
            // Reaping only needs positive absence or lifetime replacement. The
            // unchanged health read below still witnesses visibility, geometry,
            // original AX identity and membership within its original budget.
            match unsafe { np_stage_departed(window.number, window.pid, window.birth) } {
                1 => Ok(true),
                0 => Ok(false),
                _ => Err(unknown(Why::Readback)),
            }
        }
        fn create(&mut self, c: i32) -> Check<u64> {
            if let Some(fixture) = &self.fixture {
                fixture.issued(installed::Write::Create, 0, 0)?;
            }
            let mut id = 0;
            let status = unsafe { np_stage_create(c, &mut id) };
            if let Some(f) = &self.fixture {
                // The engine must record any returned ID even if the post-call journal faults.
                // The sticky refusal then prevents new writes and leaves the original intent.
                let _ = f.record(4, 0, id, status);
            }
            if status == 1 && id > 0 {
                Ok(id)
            } else {
                Err(if status == 0 {
                    fail(Why::NoDelivery)
                } else {
                    unknown(Why::Uncertain)
                })
            }
        }
        fn destroy(&mut self, c: i32, s: u64) -> Delivery {
            if self
                .fixture
                .as_ref()
                .is_some_and(|f| f.issued(installed::Write::Destroy, 0, s).is_err())
            {
                return Delivery::Refused;
            }
            let status = unsafe { np_stage_destroy(c, s) };
            if let Some(f) = &self.fixture {
                let _ = f.record(7, 0, s, status);
            }
            delivery(status)
        }
        fn move_window(&mut self, c: i32, route: Route, w: Window, s: u64, mask: u32) -> Delivery {
            if let Some(f) = &self.fixture {
                let is_canary =
                    self.canary_number == Some(w.number) && w.pid == std::process::id() as i32;
                if route != Route::Bridge
                    || (!is_canary && w != f.window())
                    || !matches!(mask, 7 | 15)
                    || f.move_issued(is_canary, mask, w.number, s).is_err()
                {
                    return Delivery::Refused;
                }
            }
            let status = unsafe { np_stage_move(c, route as u32, w.number, s, mask) };
            if let Some(f) = &self.fixture {
                let _ = f.record(if mask == 7 { 5 } else { 6 }, w.number, s, status);
            }
            delivery(status)
        }
    }
}
#[derive(Default)]
pub(super) struct System {
    pub(super) candidate: bool,
    #[cfg(target_os = "macos")]
    pub(super) fixture: Option<installed::Guard>,
    #[cfg(target_os = "macos")]
    token: Option<std::sync::Arc<mac::Reference>>,
    #[cfg(target_os = "macos")]
    canary_number: Option<u32>,
}
#[cfg(not(target_os = "macos"))]
impl Platform for System {
    type Witness = ();
    type MinimizedFocus = ();
    type OwnerReturn = ();
    fn flags(&self) -> u32 {
        0
    }
    fn target(&self) -> bool {
        false
    }
    fn connection(&self) -> Check<i32> {
        Err(Fault(UNSUPPORTED, Why::Build))
    }
    fn desktops(&self, _: i32) -> Check<Vec<Desktop>> {
        Err(Fault(UNSUPPORTED, Why::Build))
    }
    fn all(&self, _: i32) -> Check<Vec<u64>> {
        Err(Fault(UNSUPPORTED, Why::Build))
    }
    fn members(&self, _: i32, _: u64) -> Check<Rows> {
        Err(Fault(UNSUPPORTED, Why::Build))
    }
    fn spaces(&self, _: i32, _: u32) -> Check<Rows> {
        Err(Fault(UNSUPPORTED, Why::Build))
    }
    fn bind(&self, _: Window) -> Check<()> {
        Err(Fault(UNSUPPORTED, Why::Build))
    }
    fn surface(&self, _: Window) -> Check<Seen> {
        Err(Fault(UNSUPPORTED, Why::Build))
    }
    fn see(&self, _: Window, _: &()) -> Check<Seen> {
        Err(Fault(UNSUPPORTED, Why::Build))
    }
    fn create(&mut self, _: i32) -> Check<u64> {
        Err(Fault(UNSUPPORTED, Why::Build))
    }
    fn destroy(&mut self, _: i32, _: u64) -> Delivery {
        Delivery::Refused
    }
    fn move_window(&mut self, _: i32, _: Route, _: Window, _: u64, _: u32) -> Delivery {
        Delivery::Refused
    }
}
