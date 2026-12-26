// Synthetic system implementing the same single-window reverse and forward membership reads as Darwin.
use super::*;
use std::cell::{Cell, RefCell};
use std::collections::VecDeque;
use std::rc::Rc;

struct Guard {
    original_ticket:Option<(u64,u64)>,
    origin_input: Option<[u32; 5]>,
    origin_peer: Option<Request>,
    ok: Cell<bool>,
    approved: Option<Route>,
    lose_companion_while_hidden: bool,
    input_observed: bool,
}
impl Authority for Guard {
    fn original_held_peer(&self) -> Option<Request> { self.origin_peer }
    fn minimized_origin_input(&self) -> Option<[u32;5]> { self.origin_input }
    fn original_ticket(&self) -> Option<(u64,u64)> { self.original_ticket }
    fn fixture_companions(&self, _home: u64, hidden: bool) -> Check<()> {
        if hidden && self.lose_companion_while_hidden { Err(unknown(Why::Readback)) } else { Ok(()) }
    }
    fn fixture_parked_input(&self, _parking: u64) -> Check<()> {
        if self.input_observed { Ok(()) } else { Err(unknown(Why::Readback)) }
    }

    fn approved_route(&self) -> Option<Route> {
        self.approved
    }
    fn active(&self) -> Check<()> {
        self.observation()
    }
    fn observation(&self) -> Check<()> {
        if self.ok.get() {
            Ok(())
        } else {
            Err(Fault(CANCELLED, Why::Stale))
        }
    }
}

// Configured only after enrollment, then armed by the single actual move. These
// costs advance the existing virtual clock, never an OS thread or test deadline.
#[derive(Default)]
struct MoveReadProbe {
    began: Cell<Option<Instant>>,
    window: Cell<u32>,
    target: Cell<u64>,
    ack_forward_cost: Duration,
    ack_target_cost: Duration,
    ack_other_cost: Duration,
    missing_forward_for: Duration,
    missing_reverse: bool,
    present_in_other: bool,
    poll_wait_costs: RefCell<VecDeque<Duration>>,
    see_costs: RefCell<VecDeque<Duration>>,
    see_calls: Cell<u32>,
    fault_on_see: Option<(u32, Why)>,
    second_ax_miss_on_see: Option<u32>,
    changed_frame_on_see: Option<u32>,
    desktop_costs: BTreeMap<u32, Duration>,
    desktop_calls: Cell<u32>,
    revoke_on_see: Option<(u32, Rc<Cell<bool>>)>,
    revoke_on_desktop: Option<(u32, Rc<Cell<bool>>)>,
    changed_scope_on_desktop: Option<u32>,
}
struct MoveAuthority(Rc<Cell<bool>>);
impl Authority for MoveAuthority {
    fn active(&self) -> Check<()> { self.observation() }
    fn observation(&self) -> Check<()> {
        if self.0.get() { Ok(()) } else { Err(Fault(CANCELLED, Why::Stale)) }
    }
}
// The production Control checks the original request deadline, cancellation and
// epoch on every observation. Share Fake's clock so native read latency can
// expire that same authority without sleeping or issuing a replacement ticket.
struct TimedMoveAuthority {
    allowed: Rc<Cell<bool>>,
    clock: Rc<Cell<Option<Instant>>>,
    deadline: Instant,
}
impl TimedMoveAuthority {
    fn new(sys: &Fake, budget: Duration, allowed: Rc<Cell<bool>>) -> Self {
        Self { allowed, clock: sys.clock.clone(), deadline: sys.now() + budget }
    }
}
impl Authority for TimedMoveAuthority {
    fn active(&self) -> Check<()> { self.observation() }
    fn observation(&self) -> Check<()> {
        if !self.allowed.get() { return Err(Fault(CANCELLED, Why::Stale)); }
        if self.clock.get().unwrap() >= self.deadline { return Err(Fault(TIMEOUT, Why::Stale)); }
        Ok(())
    }
}
#[derive(Default)]
struct Fake {
    owner_marker: Cell<bool>,
    owner_window_receiver: Option<(Window, u64)>,
    owner_prepare_durable: bool,
    owner_peer: Cell<Option<(Lease,u64)>>,
    owner_unhides: Cell<u32>,
    owner_hide_sent: Cell<bool>,
    owner_hidden_observed: Cell<bool>,
    owner_external_returned: Cell<bool>,
    owner_current_hid: Cell<Option<[u32;5]>>,
    owner_input_before_write: Cell<Option<[u32;5]>>,
    owner_last_read: Cell<Option<(OwnerReturnRead,[u32;5])>>,
    owner_hides: Cell<u32>,
    owner_return_reads: RefCell<VecDeque<i32>>,
    owner_read_costs: RefCell<VecDeque<Duration>>,
    owner_persisted: Cell<Option<(u64, Id, Window)>>,
    clock: Rc<Cell<Option<Instant>>>,
    windows: BTreeMap<u32, (Window, u64, u64, bool)>,
    departure_read_costs: BTreeMap<u32, Duration>,
    unavailable_departures: BTreeSet<u32>,
    departure_observations: RefCell<Vec<Window>>,
    spaces: Rows,
    inventory_reads: Cell<usize>,
    inventory_snapshots: RefCell<VecDeque<Vec<u64>>>,
    moved: Vec<(Route, u32, u64, u32)>,
    destroyed: Vec<u64>,
    unrelated_space_on_create: Option<u64>,
    unrelated_space_on_destroy: Option<u64>,
    defer_space_destroy: bool,
    stale_destroy_reads: Cell<u32>,
    next: u64,
    connection: i32,
    no_effect: bool,
    switch_topology: bool,
    bystander: bool,
    opened_probe: bool,
    initial_empty_memberships: Cell<u32>,
    ambiguous_panel_membership: bool,
    probe_read_costs: VecDeque<Duration>,
    after_close_read_cost: Duration,
    probe_read_focus: VecDeque<(u32, i32)>,
    probe_gap_windows: VecDeque<u32>,
    probe_read_window: Option<Window>,
    probe_read_homes: VecDeque<u64>,
    probe_operations: Vec<launch::PanelOp>,
    probe_reads_before_first_move: Option<usize>,
    defer_probe_close: bool,
    cg_keeps_closed_probe: bool,
    probe_absence_failures: Cell<u32>,
    probe_absence_reads: Cell<u32>,
    managed_roster: Vec<Desktop>,
    desktop_snapshots: RefCell<VecDeque<Vec<Desktop>>>,
    reverse_managed_after_hide: bool,
    repeated_fullscreen: Option<u64>,
    lose_repeat_after_create: bool,
    probe_closes: u32,
    lose_focus_on_hide: bool,
    focus_changed: bool,
    replace_fixture_when_parked: bool,
    unavailable_first_return_read: bool,
    pending_unavailable_read: Cell<bool>,
    replace_fixture_on_return: bool,
    cannot_complete_return_reads: u32,
    pending_cannot_complete_return_reads: Cell<u32>,
    return_binding_read_cost: Duration,
    return_binding_observations: Cell<u32>,
    bound_reads: RefCell<Vec<Window>>,
    bound_reads_before_move: Vec<Window>,
    binding_faults: RefCell<VecDeque<Why>>,
    cannot_complete_minimized_reads: Cell<u32>,
    cannot_complete_read_cost: Duration,
    surface_read_cost: Duration,
    minimized_observations: Cell<u32>,
    confirmed_document_minimized: bool,
    missing_minimized_descriptions: bool,
    missing_unminimized_description: bool,
    unavailable_minimized_surface: Option<bool>, // false: home; true: hidden.
    minimized_surface_observations: RefCell<Vec<(u32, u64, u64)>>,
    minimize_writes: Vec<(u32, u64, bool)>,
    refuse_unminimize: bool,
    mini_focus_reads: Cell<u32>,
    mini_focus_receiver: Option<u32>,
    document_read_error: Option<Why>,
    restored_ax_frame: Option<[f64; 4]>,
    overview_cg_frame: Option<[f64; 4]>,
    overview_visible: Option<bool>,
    overview_ax_after_move: Option<Check<[f64; 4]>>,
    overview_ax_change_at: u32,
    overview_ax_reads: Cell<u32>,
    extra_reverse_entry: Option<(u64, u32)>,
    sibling_reads: RefCell<VecDeque<Option<SiblingFocus>>>,
    sibling_attempts: Cell<u32>,
    sibling_delivery: Option<Delivery>,
    sibling_action_cost: Duration,
    lost_mini_focus_at: Option<u32>,
    unminimize_returns_to_desktop: bool,
    unminimize_observation_delay: Duration,
    unminimize_observation_unavailable: bool,
    unminimize_started: Option<(u32, Instant)>,
    unminimize_extra_space: Option<(u64, Duration)>,
    unminimize_read_cost: Duration,
    unminimize_animated_reads: Cell<u32>,
    move_read_probe: Option<MoveReadProbe>,
}
impl Fake {
    fn new() -> Self {
        Self {
            spaces: Rows::from([10]),
            connection: 1,
            next: 100,
            ..Self::default()
        }
    }
    fn add(&mut self, r: &Request) {
        self.windows.insert(
            r.window,
            (
                Window {
                    number: r.window,
                    pid: r.pid,
                    birth: r.birth,
                },
                10,
                42,
                false,
            ),
        );
    }
    fn transition_space(&self, number: u32) -> Option<u64> {
        let (window, started) = self.unminimize_started?;
        let (space, duration) = self.unminimize_extra_space?;
        (window == number && self.now().saturating_duration_since(started) < duration).then_some(space)
    }
    fn moved_reads(&self) -> Option<&MoveReadProbe> {
        self.move_read_probe.as_ref().filter(|probe| probe.began.get().is_some())
    }
    fn advance(&self, duration: Duration) {
        self.clock.set(Some(self.now() + duration));
    }
}
impl Platform for Fake {
    type Witness = u64;
    type MinimizedFocus = u32;
    type OwnerReturn = u64;
    fn owner_return_marker(&self) -> bool { self.owner_marker.get() }
    fn prepare_owner_return(&self, r: &Request, ticket: u64, _c: i32, original: &u64, _hid: &[u32;5], peer: Option<OwnerReturnPeer<u64>>) -> Check<(u64,bool)> {
        self.owner_peer.set(peer.map(|p| (p.lease,p.parking)));
        if self.owner_marker.replace(true) { return Err(unknown(Why::Conflict)); }
        self.owner_persisted.set(Some((ticket,r.intent,Lease::from(r)?.window)));
        self.owner_hide_sent.set(false);
        self.owner_hidden_observed.set(false);
        self.owner_external_returned.set(false);
        self.owner_last_read.set(None);
        Ok((*original,self.owner_prepare_durable))
    }
    fn seal_owner_return(&self, _: &u64) -> Check<()> { Ok(()) }
    fn hide_original_owner<A: Authority>(&self, _: &u64, guard: &A) -> Check<()> {
        guard.active()?;
        assert!(self.owner_marker.get());
        self.owner_hides.set(self.owner_hides.get()+1);
        self.owner_hide_sent.set(true);
        Ok(())
    }
    fn returned_owner_focus(&self, token: &u64) -> Check<(u32,MinimizedHandoffEndpoint)> {
        if self.observe_owner_return(token, OwnerReturnRead::Transaction)? != OwnerReturnObservation::Visible { return Err(unknown(Why::MinimizedFocus)); }
        let endpoint = match self.owner_window_receiver {
            Some((w, _)) => MinimizedHandoffEndpoint::window(w.pid, w.birth, w.number),
            None => MinimizedHandoffEndpoint::finder_desktop(800, 1200),
        };
        Ok((3, endpoint))
    }
    fn confirm_original_receiver(&self, focus: &u32, w: Window, witness: &u64) -> Check<()> {
        if *focus == w.number && self.owner_window_receiver == Some((w, *witness)) {
            Ok(())
        } else { Err(unknown(Why::MinimizedFocus)) }
    }
    fn abort_unsent_owner_return(&self, _: &u64) -> Check<()> {
        if self.owner_hide_sent.get() { return Err(unknown(Why::RestoreFirst)); }
        self.owner_marker.set(false);
        Ok(())
    }
    fn observe_owner_return(&self, _: &u64, purpose: OwnerReturnRead) -> Check<OwnerReturnObservation> {
        if !self.owner_hide_sent.get() { return Ok(OwnerReturnObservation::HideNotSent); }
        let input = self.owner_current_hid.get().unwrap_or([7;5]);
        self.advance(self.owner_read_costs.borrow_mut().pop_front().unwrap_or_default());
        let value = OwnerReturnObservation::from_read(self.owner_return_reads.borrow_mut().pop_front().unwrap_or(0))?;
        if input != [7;5] && (purpose != OwnerReturnRead::Release || !self.owner_hidden_observed.get())
            && value != OwnerReturnObservation::ExternallyReturned { return Err(unknown(Why::RestoreFirst)); }
        self.owner_last_read.set(Some((purpose,input)));
        if value == OwnerReturnObservation::Hidden {
            if self.owner_external_returned.get() { return Err(unknown(Why::RestoreFirst)); }
            self.owner_hidden_observed.set(true);
        }
        if value == OwnerReturnObservation::ExternallyReturned
            && (purpose != OwnerReturnRead::Release || !self.owner_hidden_observed.get() || self.owner_unhides.get() != 0)
        { return Err(unknown(Why::RestoreFirst)); }
        if value == OwnerReturnObservation::ExternallyReturned { self.owner_external_returned.set(true); }
        Ok(value)
    }
    fn unhide_original_owner<A: Authority>(&self, token: &u64, purpose: OwnerReturnRead, guard: &A) -> Check<()> {
        if let Some(changed) = self.owner_input_before_write.take() { self.owner_current_hid.set(Some(changed)); }
        let current = self.owner_current_hid.get().unwrap_or([7;5]);
        if !self.owner_marker.get() || self.owner_last_read.get() != Some((purpose,current))
            || self.observe_owner_return(token, purpose)? != OwnerReturnObservation::Hidden { return Err(unknown(Why::RestoreFirst)); }
        guard.active()?;
        self.owner_unhides.set(self.owner_unhides.get()+1);
        Ok(())
    }
    fn complete_owner_return(&self, token: &u64, first: OwnerReturnObservation) -> Check<()> {
        let (purpose, input) = self.owner_last_read.get().ok_or(unknown(Why::RestoreFirst))?;
        if input != self.owner_current_hid.get().unwrap_or([7;5]) { return Err(unknown(Why::RestoreFirst)); }
        if self.observe_owner_return(token, purpose)? != first { return Err(unknown(Why::RestoreFirst)); }
        self.owner_marker.set(false);Ok(())
    }
    fn now(&self) -> Instant {
        // Synthetic scheduling follows the engine's polling interval. OS thread
        // descheduling must not turn two pending observations into a fake timeout.
        let now = self.clock.get().unwrap_or_else(Instant::now);
        self.clock.set(Some(now));
        now
    }
    fn wait(&self, duration: Duration) {
        // Native read costs advance the clock separately. Only an actual engine
        // poll consumes a scheduled wake delay, including a descheduled thread.
        let elapsed = self.moved_reads().and_then(|probe| probe.poll_wait_costs.borrow_mut().pop_front())
            .unwrap_or(duration).max(duration);
        self.advance(elapsed);
    }
    fn flags(&self) -> u32 {
        7
    }
    fn target(&self) -> bool {
        true
    }
    fn connection(&self) -> Check<i32> {
        Ok(self.connection)
    }
    fn desktops(&self, _: i32) -> Check<Vec<Desktop>> {
        let mut changed_scope = false;
        if let Some(probe) = self.moved_reads() {
            let call = probe.desktop_calls.get() + 1;
            probe.desktop_calls.set(call);
            self.advance(probe.desktop_costs.get(&call).copied().unwrap_or_default());
            if let Some((at, allowed)) = &probe.revoke_on_desktop {
                if call == *at { allowed.set(false); }
            }
            changed_scope = probe.changed_scope_on_desktop.is_some_and(|at| call >= at);
        }
        let mut snapshots = self.desktop_snapshots.borrow_mut();
        if !snapshots.is_empty() {
            return Ok(if snapshots.len() > 1 { snapshots.pop_front().unwrap() }
                else { snapshots.front().unwrap().clone() });
        }
        if !self.managed_roster.is_empty() {
            let mut roster = self.managed_roster.clone();
            if self.reverse_managed_after_hide && !self.moved.is_empty() {
                roster.reverse();
            }
            return Ok(roster);
        }
        Ok(vec![Desktop {
            display: [5; 16],
            uuid: [6; 16],
            id: 10,
            kind: if self.switch_topology || changed_scope { 4 } else { 0 },
            current: 1,
        }])
    }
    fn all(&self, _: i32) -> Check<Vec<u64>> {
        self.inventory_reads.set(self.inventory_reads.get() + 1);
        if let Some(ids) = self.inventory_snapshots.borrow_mut().pop_front() { return Ok(ids); }
        let mut ids: Vec<_> = self.spaces.iter().copied().collect();
        if let Some(&sid) = self.destroyed.last().filter(|_| self.stale_destroy_reads.get() > 0) {
            self.stale_destroy_reads.set(self.stale_destroy_reads.get() - 1);
            ids.push(sid);
        }
        if let Some(id) = self
            .repeated_fullscreen
            .filter(|_| !self.lose_repeat_after_create || self.next == 100)
        {
            ids.push(id);
            ids.sort_unstable();
        }
        Ok(ids)
    }
    fn members(&self, _: i32, s: u64) -> Check<Rows> {
        let mut set: Rows = self
            .windows
            .iter()
            .filter_map(|(&w, v)| (v.1 == s).then_some(u64::from(w)))
            .collect();
        if let Some((space, number)) = self.extra_reverse_entry && space == s {
            set.insert(u64::from(number));
        }
        if let Some(probe) = self.moved_reads().filter(|probe| probe.see_calls.get() == 0) {
            let target = s == probe.target.get();
            self.advance(if target { probe.ack_target_cost } else { probe.ack_other_cost });
            if target && probe.missing_reverse { set.remove(&u64::from(probe.window.get())); }
            if !target && probe.present_in_other { set.insert(u64::from(probe.window.get())); }
        }
        if self.bystander && s != 10 {
            set.insert(999);
        }
        for &window in self.windows.keys() {
            if self.transition_space(window) == Some(s) { set.insert(u64::from(window)); }
        }
        Ok(set)
    }
    fn spaces(&self, _: i32, w: u32) -> Check<Rows> {
        if let Some(probe) = self.moved_reads()
            .filter(|probe| probe.window.get() == w && probe.see_calls.get() == 0) {
            self.advance(probe.ack_forward_cost);
            if self.now().duration_since(probe.began.get().unwrap()) < probe.missing_forward_for {
                return Ok(Rows::new());
            }
        }
        if w == 77 && self.opened_probe {
            if self.ambiguous_panel_membership {
                return Ok(Rows::from([10, 11]));
            }
            if self.initial_empty_memberships.get() > 0 {
                self.initial_empty_memberships
                    .set(self.initial_empty_memberships.get() - 1);
                return Ok(Rows::new());
            }
        }
        let mut spaces = self
            .windows
            .get(&w)
            .map(|r| Rows::from([r.1]))
            .unwrap_or_default();
        if let Some(extra) = self.transition_space(w) { spaces.insert(extra); }
        Ok(spaces)
    }
    fn bind(&self, w: Window) -> Check<u64> {
        let t = self.windows[&w.number];
        if t.0 == w && !t.3 {
            Ok(t.2)
        } else {
            Err(unknown(Why::Identity))
        }
    }
    fn restored_document_frame(&self, _w: &u64) -> Check<[f64; 4]> {
        self.overview_ax_reads.set(self.overview_ax_reads.get() + 1);
        if self.moved_reads().is_some() && self.overview_ax_reads.get() >= self.overview_ax_change_at {
            if let Some(result) = self.overview_ax_after_move { return result; }
        }
        Ok(self.restored_ax_frame.unwrap_or([0., 0., 100., 100.]))
    }
    fn restored_document_candidate(&self, witness: &u64) -> Option<u64> {
        (*witness >> 32 != 0).then_some(*witness >> 32)
    }
    fn adopt_minimized(&self, w: Window, original: &u64) -> Check<u64> {
        let t = self.windows[&w.number];
        let same = *original == t.2 || (*original >> 32 == t.2 && *original as u32 == w.number);
        if t.0 == w && t.3 && same { Ok((t.2 << 32) | u64::from(w.number)) }
        else { Err(unknown(Why::MinimizedOrAX)) }
    }
    fn minimized(&self, witness: &u64) -> Check<bool> {
        self.minimized_observations.set(self.minimized_observations.get() + 1);
        let unavailable = self.cannot_complete_minimized_reads.get();
        if unavailable > 0 {
            self.cannot_complete_minimized_reads.set(unavailable - 1);
            self.advance(self.cannot_complete_read_cost);
            return Err(unknown(Why::AXCannotComplete));
        }
        if *witness >> 32 > 0 {
            let number = *witness as u32;
            if let Some((pending, since)) = self.unminimize_started {
                if pending == number { self.advance(self.unminimize_read_cost); }
                if pending == number && self.now().saturating_duration_since(since) < self.unminimize_observation_delay {
                    return if self.unminimize_observation_unavailable { Err(unknown(Why::AXCannotComplete)) } else { Ok(true) };
                }
            }
            return Ok(self.windows[&number].3);
        }
        Ok(self.confirmed_document_minimized)
    }
    fn minimized_focus(&self, _w: Window) -> Check<u32> {
        let count = self.mini_focus_reads.get() + 1;
        self.mini_focus_reads.set(count);
        if self.lost_mini_focus_at == Some(count) { return Err(unknown(Why::MinimizedFocus)); }
        Ok(self.mini_focus_receiver.unwrap_or(3))
    }
    fn confirm_minimized_focus(&self, w: Window, focus: &u32) -> Check<()> {
        if self.minimized_focus(w)? == *focus { Ok(()) } else { Err(unknown(Why::MinimizedFocus)) }
    }
    fn physical_input(&self) -> Check<[u32; 5]> { Ok([7; 5]) }
    fn sibling_focus(&self, original: &u32, _target: &u64, receiver: &u64, proof: &SiblingScope) -> Check<SiblingFocus> {
        if *original != proof.receiver || self.windows[&proof.receiver].2 != *receiver || proof.hid != [7; 5] {
            return Err(unknown(Why::Identity));
        }
        self.sibling_reads.borrow_mut().pop_front().flatten().ok_or(unknown(Why::MinimizedFocus))
    }
    fn return_sibling_focus<F: Fn() -> bool>(&self, _original: &u32, _target: &u64, _receiver: &u64,
                                          proof: &SiblingScope, allowed: &F) -> Delivery {
        self.advance(self.sibling_action_cost);
        if !allowed() || proof.hid != [7; 5] { return Delivery::Refused; }
        self.sibling_attempts.set(self.sibling_attempts.get() + 1);
        self.sibling_delivery.unwrap_or(Delivery::Accepted)
    }
    fn clear_minimized<A: Authority>(&mut self, w: Window, witness: &u64, focus: &u32, a: &A) -> Delivery {
        if self.confirm_minimized_focus(w, focus).is_err() || a.active().is_err() { return Delivery::Refused; }
        if *witness as u32 != w.number || *witness >> 32 != self.windows[&w.number].2 || self.refuse_unminimize { return Delivery::Refused; }
        let t = self.windows.get_mut(&w.number).unwrap();
        self.minimize_writes.push((w.number, t.1, false));
        t.3 = false;
        if self.unminimize_returns_to_desktop { t.1 = 10; }
        self.unminimize_started = Some((w.number, self.now()));
        Delivery::Accepted
    }
    fn canary(&mut self, op: launch::PanelOp, guard: &impl Authority) -> Check<launch::Panel> {
        let n = 77;
        self.probe_operations.push(op);
        if self.probe_closes > 0 && matches!(op, launch::PanelOp::Read | launch::PanelOp::Identity) {
            self.advance(self.after_close_read_cost);
        }
        if op == launch::PanelOp::Read {
            let cost = self.probe_read_costs.pop_front().unwrap_or_default();
            self.advance(cost);
            if let Some(home) = self.probe_read_homes.pop_front() {
                if let Some(window) = self.windows.get_mut(&n) { window.1 = home; }
            }
        }
        if op == launch::PanelOp::Open {
            guard.active()?;
            if self.opened_probe {
                return Err(fail(Why::Stale));
            }
            self.add(&request(n, READBACK, 1));
            self.windows.get_mut(&n).unwrap().2 = 77;
            self.opened_probe = true;
        } else if op == launch::PanelOp::Close {
            guard.active()?;
            self.probe_closes += 1;
            if !self.defer_probe_close {
                self.windows.remove(&n);
            }
        }
        let exists = self.windows.contains_key(&n);
        let (focus_same, focus_read_error) = if matches!(op, launch::PanelOp::Identity | launch::PanelOp::Close) {
            (0, 0) // These operations never supply a positive focus observation.
        } else if op == launch::PanelOp::Read {
            self.probe_read_focus.pop_front().unwrap_or(((!self.focus_changed) as u32, 0))
        } else { ((!self.focus_changed) as u32, 0) };
        let mut panel = launch::Panel {
            number: if self.opened_probe { n } else { 0 },
            pid: std::process::id() as i32,
            birth: 123,
            opened: self.opened_probe as u32,
            registered: exists as u32,
            absent: (!exists) as u32,
            focus_same,
            close_issued: (self.probe_closes > 0) as u32,
            focus_read_error,
            frontmost_gap_window: if op == launch::PanelOp::Read {
                self.probe_gap_windows.pop_front().unwrap_or(0)
            } else { 0 },
        };
        if matches!(op, launch::PanelOp::Read | launch::PanelOp::Identity) {
            if let Some(changed) = self.probe_read_window {
                panel.number = changed.number; panel.pid = changed.pid; panel.birth = changed.birth;
            }
        }
        Ok(panel)
    }
    fn absent(&self, n: u32) -> Check<bool> {
        if n == 77 && self.probe_closes > 0 && !self.windows.contains_key(&n) {
            self.probe_absence_reads.set(self.probe_absence_reads.get() + 1);
            if self.probe_absence_failures.get() > 0 {
                self.probe_absence_failures.set(self.probe_absence_failures.get() - 1);
                return Err(unknown(Why::Readback));
            }
        }
        Ok(!self.windows.contains_key(&n) && !(n == 77 && self.cg_keeps_closed_probe))
    }
    fn departed(&self, w: Window) -> Check<bool> {
        self.departure_observations.borrow_mut().push(w);
        self.advance(self.departure_read_costs.get(&w.number).copied().unwrap_or_default());
        if self.unavailable_departures.contains(&w.number) { return Err(unknown(Why::Readback)); }
        Ok(self.windows.get(&w.number).is_some_and(|r| r.0 != w) || self.absent(w.number)?)
    }
    fn transparent_canary(&self, w: &u64) -> bool {
        *w == 77
    }
    fn surface(&self, w: Window) -> Check<Seen> {
        self.advance(self.surface_read_cost);
        if self.pending_unavailable_read.replace(false) { return Err(unknown(Why::Readback)); }
        let t = self.windows[&w.number];
        if (self.missing_minimized_descriptions && t.3) || (self.missing_unminimized_description &&
            self.unminimize_started.is_some_and(|(number, _)| number == w.number)) {
            return Err(unknown(Why::Readback));
        }
        if t.0 == w {
            let animated = self.transition_space(w.number).is_some();
            if animated { self.unminimize_animated_reads.set(self.unminimize_animated_reads.get() + 1); }
            Ok(Seen {
                visible: self.overview_visible.filter(|_| t.1 == 10).unwrap_or(
                    animated || (!t.3 && w.number != 77 && if self.managed_roster.is_empty() { t.1 == 10 }
                        else { self.managed_roster.iter().any(|d| d.id == t.1 && d.current == 1) })),
                rect: if animated { [439., 530., 512., 203.] }
                    else if t.1 == 10 { self.overview_cg_frame.unwrap_or([0., 0., 100., 100.]) }
                    else { [0., 0., 100., 100.] },
            })
        } else {
            Err(unknown(Why::Identity))
        }
    }
    fn see(&self, w: Window, lease: &u64) -> Check<Seen> {
        let mut surface = self.surface(w)?;
        if *lease >> 32 == 0 && let Some(reason) = self.document_read_error { return Err(unknown(reason)); }
        let t = self.windows[&w.number];
        self.return_binding_observations.set(self.return_binding_observations.get() + 1);
        if !((t.2 == *lease && !t.3) || (*lease as u32 == w.number && *lease >> 32 == t.2)) {
            return Err(unknown(Why::Identity));
        }
        if let Some(fault) = self.binding_faults.borrow_mut().pop_front() { return Err(unknown(fault)); }
        let unavailable = self.pending_cannot_complete_return_reads.get();
        if unavailable > 0 {
            self.pending_cannot_complete_return_reads.set(unavailable - 1);
            self.advance(self.return_binding_read_cost);
            return Err(unknown(Why::AXCannotComplete));
        }
        if let Some(probe) = self.moved_reads().filter(|probe| probe.window.get() == w.number) {
            let call = probe.see_calls.get() + 1;
            probe.see_calls.set(call);
            self.advance(probe.see_costs.borrow_mut().pop_front().unwrap_or_default());
            if let Some((at, allowed)) = &probe.revoke_on_see {
                if call == *at { allowed.set(false); }
            }
            if probe.second_ax_miss_on_see == Some(call) { return Err(unknown(Why::AXCannotComplete)); }
            if let Some((at, fault)) = probe.fault_on_see {
                if call == at { return Err(unknown(fault)); }
            }
            if probe.changed_frame_on_see.is_some_and(|at| call >= at) { surface.rect[0] += 1.; }
        }
        self.bound_reads.borrow_mut().push(w);
        Ok(surface)
    }
    fn see_minimized(&self, c: i32, w: Window, witness: &u64, target: u64, other: u64) -> Check<Seen> {
        let t = self.windows[&w.number];
        if !self.missing_minimized_descriptions || !t.3 { return self.see(w, witness); }
        self.minimized_surface_observations.borrow_mut().push((w.number, target, other));
        if c != self.connection || t.0 != w || *witness >> 32 != t.2 || *witness as u32 != w.number {
            return Err(unknown(Why::Identity));
        }
        if self.unavailable_minimized_surface == Some(other != 0) {
            return Err(unknown(Why::Readback));
        }
        // The platform's paired proof is tested by minimized-surface-selftest.c.
        // This fixture verifies that the actual engine supplies the original
        // adopted witness and the correct two Space roles at each callsite.
        let number = u64::from(w.number);
        if self.spaces(c, w.number)? != Rows::from([target]) || !self.members(c, target)?.contains(&number)
            || (other != 0 && self.members(c, other)?.contains(&number)) {
            return Err(unknown(Why::Membership));
        }
        Ok(Seen { visible: false, rect: [0., 0., 100., 100.] })
    }
    fn create(&mut self, _: i32) -> Check<u64> {
        self.next += 1;
        self.spaces.insert(self.next);
        if let Some(unrelated) = self.unrelated_space_on_create { self.spaces.insert(unrelated); }
        Ok(self.next)
    }
    fn destroy(&mut self, _: i32, s: u64) -> Delivery {
        assert!(
            !self.windows.contains_key(&77) && !self.cg_keeps_closed_probe,
            "the owned probe must disappear in AppKit and CG before destroying its Space"
        );
        self.destroyed.push(s);
        if !self.defer_space_destroy { self.spaces.remove(&s); }
        if let Some(unrelated) = self.unrelated_space_on_destroy { self.spaces.insert(unrelated); }
        Delivery::Accepted
    }
    fn move_window(&mut self, _: i32, route: Route, w: Window, s: u64, mask: u32) -> Delivery {
        self.bound_reads_before_move = self.bound_reads.borrow().clone();
        if let Some(probe) = &self.move_read_probe {
            probe.began.set(Some(self.now()));
            probe.window.set(w.number);
            probe.target.set(s);
        }
        if self.moved.is_empty() {
            self.probe_reads_before_first_move = Some(self.probe_operations.iter()
                .filter(|op| **op == launch::PanelOp::Read).count());
        }
        self.moved.push((route, w.number, s, mask));
        if self.lose_focus_on_hide && mask == 7 && w.number == 77 {
            self.focus_changed = true;
        }
        if !self.no_effect {
            self.windows.get_mut(&w.number).unwrap().1 = s;
            if self.replace_fixture_when_parked && w.number != 77 && mask == 7 {
                self.windows.get_mut(&w.number).unwrap().2 += 1;
            }
            if mask == 15 {
                self.pending_unavailable_read.set(self.unavailable_first_return_read);
                self.pending_cannot_complete_return_reads.set(self.cannot_complete_return_reads);
                self.return_binding_observations.set(0);
                if self.replace_fixture_on_return { self.windows.get_mut(&w.number).unwrap().2 += 1; }
            }
        }
        Delivery::Accepted
    }
}
#[cfg(target_os = "macos")]
fn installed_fixture() -> (State<Fake>, Guard, Window) {
    let (mut s, g) = setup();
    let mut enrolled = request(5, READBACK, 42);
    enrolled.pid = std::process::id() as i32 + 1;
    s.sys.add(&enrolled);
    let w = s.sys.windows[&5].0;
    (s, g, w)
}
#[cfg(target_os = "macos")]
#[test]
fn standalone_panel_never_moves_an_external_window_or_releases_a_pending_close() {
    for deferred in [false, true] {
        let (mut state, guard, ordinary) = installed_fixture();
        state.sys.defer_probe_close = deferred;
        let verdict = installed::replay_panel(&mut state, &guard);
        assert_eq!(
            state.sys.moved.iter().map(|m| m.1).collect::<Vec<_>>(),
            vec![77, 77]
        );
        assert_eq!(state.sys.windows[&ordinary.number].1, 10);
        assert_eq!(state.sys.probe_closes, 1);
        if deferred {
            assert_eq!(verdict, (UNKNOWN, 0, 0));
            assert!(state.sys.destroyed.is_empty() && state.route.is_none());
        } else {
            assert_eq!(verdict, (PASS, 2, 1));
            assert_eq!(state.sys.destroyed, vec![101]);
        }
    }
}

#[cfg(target_os = "macos")]
#[test]
fn panel_waits_for_registration_and_refuses_unresolved_membership_before_dispatch() {
    for (empty, ambiguous, should_move) in
        [(2, false, true), (0, true, false), (u32::MAX, false, false)]
    {
        let (mut state, guard, _) = installed_fixture();
        state.sys.initial_empty_memberships.set(empty);
        state.sys.ambiguous_panel_membership = ambiguous;
        let (status, _, clean) = installed::replay_panel(&mut state, &guard);
        assert_eq!(status, if should_move { PASS } else { UNKNOWN },
            "initial empty reads={empty}, ambiguous={ambiguous}");
        assert_eq!(state.sys.moved.len(), if should_move { 2 } else { 0 });
        assert_eq!(state.sys.next, if should_move { 101 } else { 100 });
        assert_eq!(state.sys.probe_closes, 1);
        assert_eq!(clean, 1);
    }
}
#[cfg(target_os = "macos")]
#[test]
fn full_inventory_multiplicity_must_survive_create_and_cleanup_before_external_admission() {
    for lose in [false, true] {
        let (mut s, guard, _) = installed_fixture();
        let home = s.sys.desktops(1).unwrap()[0];
        s.sys.managed_roster = vec![
            home,
            Desktop {
                id: 11,
                uuid: [8; 16],
                kind: 4,
                current: 0,
                ..home
            },
        ];
        s.sys.spaces.insert(11);
        s.sys.repeated_fullscreen = Some(11);
        s.sys.lose_repeat_after_create = lose;
        let result = installed::replay_panel(&mut s, &guard);
        if lose {
            assert_ne!(result.0, PASS);
            // This isolated receipt keeps its complete inventory requirement,
            // but an unrelated raw change does not invalidate our own canary.
            assert!(s.sys.moved.iter().all(|(_, number, _, _)| *number == 77));
            assert_eq!(s.sys.destroyed, vec![101]);
        } else {
            assert_eq!(result, (PASS, 2, 1));
            assert_eq!(s.sys.all(1).unwrap(), vec![10, 11, 11]);
        }
    }
}
#[cfg(target_os = "macos")]
#[test]
fn installed_cycle_uses_two_distinct_owners_ordinary_fixture_returns_and_both_parking_ids_disappear(
) {
    let (mut s, g, w) = installed_fixture();
    let (result, proof) = installed::replay(&mut s, w, &g, || ());
    assert_eq!(result, PASS);
    assert_eq!(proof, [2, 2, 2, 2, 1, 1, 1, 77]);
    assert_eq!(
        s.sys.moved,
        vec![
            (Route::Bridge, 77, 101, 7),
            (Route::Bridge, 77, 10, 15),
            (Route::Bridge, 5, 102, 7),
            (Route::Bridge, 5, 10, 15)
        ]
    );
    assert_eq!(s.sys.destroyed, vec![101, 102]);
    assert_eq!(s.sys.spaces, Rows::from([10]));
    assert!(s.owned.is_empty() && s.slots.is_empty());
}
#[cfg(target_os = "macos")]
#[test]
fn installed_cycle_does_not_acquire_fixture_after_failed_canary_or_superseding_input() {
    let (mut s, g, w) = installed_fixture();
    s.sys.defer_probe_close = true;
    let (result, proof) = installed::replay(&mut s, w, &g, || {
        panic!("must not reach the external window")
    });
    assert_ne!(result, PASS);
    assert_eq!(proof[1], 0);
    assert_eq!(proof[4], 0);
    assert!(s.sys.moved.iter().all(|(_, id, _, _)| *id == 77));
    let (mut s, g, w) = installed_fixture();
    let (result, proof) = installed::replay(&mut s, w, &g, || g.ok.set(false));
    assert_ne!(result, PASS);
    assert_eq!(proof[1], 0);
    assert_eq!(proof[4], 1);
    assert!(s.sys.moved.iter().all(|(_, id, _, _)| *id == 77));
}
#[cfg(target_os = "macos")]
#[test]
fn loss_of_companion_or_input_refuses_qualification_but_returns_the_original_once() {
    for lost_companion in [false, true] {
        let (mut state, mut guard, window) = installed_fixture();
        guard.lose_companion_while_hidden = lost_companion;
        guard.input_observed = lost_companion;
        let (status, proof) = installed::replay(&mut state, window, &guard, || ());
        assert_ne!(status, PASS);
        assert_eq!(proof[2], 2, "independent returned-window proofs");
        assert!(state.owned.is_empty() && state.slots.is_empty());
        let moves: Vec<_> = state.sys.moved.iter().filter(|action| action.1 == window.number).collect();
        assert_eq!(moves.len(), 2);
        assert_eq!(moves[1].2, 10);
        assert_eq!(state.sys.spaces, Rows::from([10]));
    }
}
#[cfg(target_os = "macos")]
#[test]
fn replacement_ax_object_preserves_ownership_without_an_unproven_restore_or_resend() {
    let (mut s, g, w) = installed_fixture();
    s.sys.replace_fixture_when_parked = true;
    let (result, proof) = installed::replay(&mut s, w, &g, || ());
    assert_ne!(result, PASS);
    assert_eq!(proof[6], 0);
    assert_eq!(
        s.sys.moved.iter().filter(|(_, id, _, _)| *id == 5).count(),
        1
    );
    assert!(s.owned.contains_key(&w));
    assert!(s.sys.spaces.contains(&102));
}
#[cfg(target_os = "macos")]
#[test]
fn own_pid_cannot_be_misrepresented_as_the_external_ordinary_subject() {
    let (mut s, g, mut w) = installed_fixture();
    w.pid = std::process::id() as i32;
    let (result, _) = installed::replay(&mut s, w, &g, || panic!("must refuse"));
    assert_eq!(result, FAIL);
    assert!(s.sys.moved.is_empty() && !s.sys.opened_probe);
}
fn request(number: u32, operation: u32, i: u8) -> Request {
    Request {
        backend: SPACES,
        operation,
        intent: [i; 16],
        group: [4; 16],
        display: [5; 16],
        native_space: [6; 16],
        member: [number as u8; 16],
        pid: std::process::id() as i32,
        window: number,
        birth: 123,
        native_id: 10,
        generation: [8; 16],
        lifetime: [number as u8; 16],
        frame: Rect {
            x: 0.,
            y: 0.,
            width: 100.,
            height: 100.,
        },
        ..Request::default()
    }
}
fn setup() -> (State<Fake>, Guard) {
    let mut s = State::new(Fake::new());
    for n in 1..=3 {
        s.sys.add(&request(n, READBACK, 1));
    }
    (
        s,
        Guard {
            original_ticket:None,
            origin_input:None, origin_peer:None,
            ok: Cell::new(true),
            approved: None,
            lose_companion_while_hidden: false,
            input_observed: true,
        },
    )
}
#[test]
fn symbols_do_not_qualify_and_foreign_or_missing_fixture_cannot_probe() {
    let (mut s, a) = setup();
    assert_eq!(s.run(&request(1, PROBE, 1), &a).status, UNKNOWN);
    assert_eq!(s.run(&request(1, HIDE, 2), &a).status, UNSUPPORTED);
    let mut r = request(1, TRIAL, 3);
    r.pid += 1;
    assert_eq!(s.run(&r, &a).status, FAIL);
    assert!(s.sys.moved.is_empty() && s.sys.destroyed.is_empty());
}
#[test]
fn distinct_routes_need_their_own_actual_trial_and_destruction() {
    for (route, flag) in [(Route::Classic, TRIAL_CLASSIC), (Route::Bridge, 0)] {
        let (mut s, a) = setup();
        let mut r = request(1, TRIAL, 1);
        r.flags = flag;
        assert_eq!(s.run(&r, &a).status, PASS);
        assert_eq!(s.route, Some(route));
        assert_eq!(s.sys.moved, vec![(route, 1, 101, 7), (route, 1, 10, 15)]);
        assert_eq!(s.sys.destroyed, vec![101]);
        assert_eq!(s.sys.spaces, Rows::from([10]));
        assert_eq!(s.run(&request(1, HEALTH, 2), &a).status, PASS);
    }
}
#[test]
fn two_exact_siblings_use_one_group_space_and_bystander_never_moves() {
    let (mut s, a) = setup();
    assert_eq!(s.run(&request(1, TRIAL, 1), &a).status, PASS);
    let ah = s.run(&request(1, HIDE, 2), &a);
    let bh = s.run(&request(2, HIDE, 3), &a);
    assert_eq!((ah.status, bh.status), (PASS, PASS));
    assert_eq!(ah.native_id, bh.native_id);
    assert_eq!(s.run(&request(2, READBACK, 4), &a).flags & HIDDEN, HIDDEN);
    let shown = s.run(&request(2, SHOW, 5), &a);
    assert_eq!((shown.status, shown.native_id), (PASS, 10));
    assert!(s.sys.spaces.contains(&ah.native_id));
    assert_eq!(s.run(&request(1, RESTORE, 6), &a).status, PASS);
    assert!(!s.sys.spaces.contains(&ah.native_id));
    assert!(s.sys.moved.iter().all(|m| m.1 != 3));
}
#[test]
fn uninitialized_inactive_desktop_is_observed_without_becoming_an_authorized_home() {
    let (mut s, a) = setup();
    let home = s.sys.desktops(1).unwrap()[0];
    s.sys.managed_roster = vec![Desktop { id: 1, uuid: [0; 16], current: 0, ..home }, home];
    s.sys.spaces.insert(1);
    assert_eq!(s.run(&request(1, TRIAL, 1), &a).status, PASS);
    assert_eq!(s.run(&request(1, HIDE, 2), &a).status, PASS);
    assert_eq!(s.run(&request(1, SHOW, 3), &a).status, PASS);
    assert_eq!(s.sys.spaces, Rows::from([1, 10]));
    assert_eq!(s.sys.managed_roster[0].uuid, [0; 16], "no fabricated native identity");
    let count = s.sys.moved.len();
    let mut invented = request(1, HIDE, 4);
    invented.native_id = 1;
    invented.native_space = [9; 16];
    assert_ne!(s.run(&invented, &a).status, PASS);
    assert_eq!(s.sys.moved.len(), count);
}
#[test]
fn unknown_uuid_never_authorizes_a_retained_home_and_stays_in_the_baseline() {
    let (mut s, a) = setup();
    let home = s.sys.desktops(1).unwrap()[0];
    let bound = Lease::from(&request(1, HIDE, 1)).unwrap().slot.home;
    s.sys.managed_roster = vec![Desktop { id: 1, uuid: [0; 16], current: 0, ..home }, home];
    let baseline = s.topology(1, bound).unwrap();
    s.sys.managed_roster[0].uuid = [7; 16];
    assert!(s.scope(1, bound, &baseline, &a).is_err(), "metadata change is still an interruption");
    for current in [0, 1] {
        s.sys.managed_roster = vec![Desktop { uuid: [0; 16], current, ..home },
            Desktop { id: 11, uuid: [8; 16], current: 1-current, ..home }];
        assert!(s.topology(1, bound).is_err(), "unknown current={current} home is never actionable");
    }
    assert!(s.sys.moved.is_empty());
}
#[test]
fn switching_to_an_uninitialized_desktop_keeps_health_and_returns_only_the_original_home() {
    let (mut s, a) = setup();
    let home = s.sys.desktops(1).unwrap()[0];
    let bound = Lease::from(&request(1, HIDE, 1)).unwrap().slot.home;
    s.sys.managed_roster = vec![Desktop { id: 1, uuid: [0; 16], current: 0, ..home }, home];
    s.sys.spaces.insert(1);
    assert_eq!(s.run(&request(1, TRIAL, 1), &a).status, PASS);
    assert_eq!(s.run(&request(1, HIDE, 2), &a).status, PASS);
    assert_eq!(s.run(&request(2, HIDE, 3), &a).status, PASS);
    let original_topology = s.topology(1, bound).unwrap();
    let writes = s.sys.moved.len();
    s.sys.managed_roster[0].current = 1;
    s.sys.managed_roster[1].current = 0;
    assert!(s.scope(1, bound, &original_topology, &a).is_err(),
        "a system desktop change still interrupts a transaction using the old topology");
    let switched = s.topology(1, bound).unwrap();
    s.observe_health();
    assert!(!s.failed);
    assert_eq!(s.run(&request(1, HEALTH, 4), &a).status, PASS);
    assert_eq!(s.sys.moved.len(), writes, "observing an unrelated current Desktop does not move windows");
    let result = s.run(&launch_request(RELEASE_SPACES), &a);
    assert_eq!((result.status, result.owned), (PASS, 0));
    assert!(s.owned.is_empty() && s.slots.is_empty());
    assert_eq!(s.sys.moved.len(), writes + 2);
    assert!(s.sys.moved[writes..].iter().all(|(_, number, destination, _)|
        [1, 2].contains(number) && *destination == home.id));
    assert!(s.sys.windows.values().all(|window| window.1 == home.id));
    assert_eq!(s.sys.spaces, Rows::from([1, home.id]));
    assert_eq!(s.sys.desktops(1).unwrap(), switched, "no UUID is synthesized and the user's Desktop stays current");
}
#[test]
fn an_uninitialized_current_desktop_does_not_hide_topology_or_bound_home_changes() {
    let (mut s, a) = setup();
    let home = s.sys.desktops(1).unwrap()[0];
    let bound = Lease::from(&request(1, HIDE, 1)).unwrap().slot.home;
    let roster = vec![Desktop { id: 1, uuid: [0; 16], current: 1, ..home }, Desktop { current: 0, ..home }];
    s.sys.managed_roster = roster.clone();
    let baseline = s.topology(1, bound).unwrap();
    for change in ["uuid", "id", "kind", "home"] {
        s.sys.managed_roster = roster.clone();
        match change {
            "uuid" => s.sys.managed_roster[0].uuid = [7; 16],
            "id" => s.sys.managed_roster[0].id = 2,
            "kind" => s.sys.managed_roster[0].kind = 4,
            "home" => s.sys.managed_roster[1].uuid = [8; 16],
            _ => unreachable!(),
        }
        assert!(s.scope(1, bound, &baseline, &a).is_err(), "{change}");
    }
    assert!(s.sys.moved.is_empty());
}
#[test]
fn retained_release_returns_home_while_the_system_changes_current_spaces_or_order() {
    for change in ["current", "native-added", "order"] {
        let (mut state, authority) = setup();
        let home = state.sys.desktops(1).unwrap()[0];
        let other = Desktop { id: 11, uuid: [7; 16], kind: 4, current: 0, ..home };
        let opening = vec![home, other];
        state.sys.managed_roster = opening.clone();
        state.sys.spaces.insert(other.id);
        assert_eq!(state.run(&request(1, TRIAL, 1), &authority).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &authority).status, PASS);
        assert_eq!(state.run(&request(2, HIDE, 3), &authority).status, PASS);
        let originals = [state.sys.windows[&1].0, state.sys.windows[&2].0];
        let writes = state.sys.moved.len();
        let reads = state.sys.bound_reads.borrow().len();
        let mut changed = opening.clone();
        match change {
            "current" => { changed[0].current = 0; changed[1].current = 1; }
            "native-added" => {
                changed[0].current = 0;
                changed.push(Desktop { id: 12, uuid: [8; 16], kind: 4, current: 1, ..home });
                state.sys.spaces.insert(12);
            }
            "order" => changed.reverse(),
            _ => unreachable!(),
        }
        state.sys.managed_roster = changed.clone();
        let mut snapshots = VecDeque::from([opening]);
        if change == "native-added" {
            // The complete original-home roster can precede a settled current
            // header during AppKit's real native full-screen transition.
            let mut transitioning = changed.clone();
            for desktop in &mut transitioning { desktop.current = 0; }
            snapshots.push_back(transitioning);
        }
        snapshots.push_back(changed.clone());
        *state.sys.desktop_snapshots.borrow_mut() = snapshots;
        let result = state.run(&launch_request(RELEASE_SPACES), &authority);
        assert_eq!((result.status, result.owned), (PASS, 0), "{change}");
        assert!(state.owned.is_empty() && state.slots.is_empty(), "{change}");
        assert_eq!(state.sys.moved.len(), writes + 2, "each original is returned once: {change}");
        assert!(state.sys.moved[writes..].iter().all(|(_, number, destination, mask)|
            [1, 2].contains(number) && *destination == home.id && *mask == 15), "{change}");
        for original in originals {
            assert_eq!((state.sys.windows[&original.number].0, state.sys.windows[&original.number].1),
                (original, home.id), "{change}");
            assert!(state.sys.bound_reads.borrow()[reads..].iter().filter(|&&window| window == original).count() >= 4,
                "both complete original-window views remain required: {change}");
        }
        assert_eq!(state.sys.desktops(1).unwrap(), changed, "return never restores the old native topology");
        assert_eq!(state.sys.spaces, changed.iter().map(|d| d.id).collect(), "only owned parking is removed");
    }
}
#[test]
fn retained_release_retries_only_a_transient_pre_move_ax_miss() {
    let (mut state, authority) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &authority).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &authority).status, PASS);
    assert_eq!(state.run(&request(2, HIDE, 3), &authority).status, PASS);
    let writes = state.sys.moved.len();
    state.sys.cannot_complete_minimized_reads.set(1);
    state.sys.cannot_complete_read_cost = Duration::from_millis(230);
    let result = state.run(&launch_request(RELEASE_SPACES), &authority);
    assert_eq!((result.status, result.owned), (PASS, 0));
    assert!(state.owned.is_empty() && state.slots.is_empty());
    assert_eq!(state.sys.moved.len(), writes + 2);
    for number in [1, 2] {
        assert_eq!(state.sys.windows[&number].1, 10);
        assert_eq!(state.sys.moved[writes..].iter()
            .filter(|(_, n, destination, _)| *n == number && *destination == 10).count(), 1);
    }
}
#[test]
fn retained_release_does_not_write_after_persistent_late_or_changed_pre_move_ax_read() {
    for change in ["persistent", "late", "changed-home"] {
        let (mut state, authority) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &authority).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &authority).status, PASS);
        let original = state.sys.windows[&1].0;
        let lease = state.owned[&original].lease;
        let parking = state.slots[&lease.slot].id;
        let writes = state.sys.moved.len();
        let destroyed = state.sys.destroyed.len();
        state.sys.minimized_observations.set(0);
        state.sys.cannot_complete_minimized_reads.set(if change == "persistent" { 2 } else { 1 });
        state.sys.cannot_complete_read_cost = if change == "late" {
            AX_OBSERVATION_BUDGET
        } else { Duration::from_millis(230) };
        if change == "changed-home" {
            let home = state.sys.desktops(1).unwrap()[0];
            let replaced = Desktop { uuid: [9; 16], ..home };
            *state.sys.desktop_snapshots.borrow_mut() =
                VecDeque::from([vec![home], vec![replaced]]);
        }
        let result = state.run(&launch_request(RELEASE_SPACES), &authority);
        assert_eq!(result.status, UNKNOWN, "{change}");
        assert_eq!(result.owned, 1, "{change}");
        if change != "changed-home" {
            assert_eq!(result.detail, Why::AXCannotComplete as u32, "{change}");
        }
        assert_eq!(state.sys.minimized_observations.get(), if change == "persistent" { 2 } else { 1 }, "{change}");
        assert!(state.owned.contains_key(&original) && state.slots.contains_key(&lease.slot));
        assert_eq!(state.sys.windows[&1].1, parking);
        assert_eq!(state.sys.moved.len(), writes, "{change}");
        assert_eq!(state.sys.destroyed.len(), destroyed, "{change}");
    }
}
#[test]
fn ordinary_show_does_not_inherit_the_release_only_ax_retry() {
    let (mut state, authority) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &authority).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &authority).status, PASS);
    let original = state.sys.windows[&1].0;
    let lease = state.owned[&original].lease;
    let top = state.sys.desktops(1).unwrap();
    let route = state.route.unwrap();
    let writes = state.sys.moved.len();
    state.sys.minimized_observations.set(0);
    state.sys.cannot_complete_minimized_reads.set(1);
    let result = state.restore_member(1, lease, route, WindowScope::Transaction(&top), &authority, false);
    assert!(matches!(result, Err(Fault(UNKNOWN, Why::AXCannotComplete))));
    assert_eq!(state.sys.minimized_observations.get(), 1);
    assert_eq!(state.sys.moved.len(), writes);
    assert!(state.owned.contains_key(&original));
}
#[test]
fn retained_release_rejects_a_lost_home_replaced_receiver_or_managed_parking() {
    for change in ["home-removed", "home-replaced", "receiver", "parking-managed"] {
        let (mut state, authority) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &authority).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &authority).status, PASS);
        let original = state.sys.windows[&1].0;
        let lease = state.owned[&original].lease;
        let parking = state.slots[&lease.slot].id;
        let home = state.sys.desktops(1).unwrap()[0];
        state.sys.managed_roster = vec![home];
        match change {
            "home-removed" => state.sys.managed_roster[0].id = 11,
            "home-replaced" => state.sys.managed_roster[0].uuid = [9; 16],
            "receiver" => state.sys.windows.get_mut(&1).unwrap().2 += 1,
            "parking-managed" => state.sys.managed_roster.push(
                Desktop { id: parking, uuid: [9; 16], kind: 4, current: 0, ..home }),
            _ => unreachable!(),
        }
        let writes = state.sys.moved.len();
        let destroyed = state.sys.destroyed.len();
        let result = state.run(&launch_request(RELEASE_SPACES), &authority);
        assert_ne!(result.status, PASS, "{change}");
        assert!(state.owned.contains_key(&original) && state.slots.contains_key(&lease.slot), "{change}");
        assert_eq!(state.sys.moved.len(), writes, "no changed original can authorize return: {change}");
        assert_eq!(state.sys.destroyed.len(), destroyed, "{change}");
        assert_eq!(state.sys.windows[&1].1, parking, "{change}");
    }
}
#[test]
fn different_catalogue_generation_cannot_resume_a_parked_window() {
    let (mut s, a) = setup();
    assert_eq!(s.run(&request(1, TRIAL, 1), &a).status, PASS);
    assert_eq!(s.run(&request(1, HIDE, 2), &a).status, PASS);
    let writes = s.sys.moved.len();
    let mut other = request(1, RESTORE, 3);
    other.generation = [11; 16];
    assert_ne!(s.run(&other, &a).status, PASS);
    assert_eq!((s.sys.moved.len(), s.owned.len()), (writes, 1));
    assert_eq!(s.run(&request(1, RESTORE, 4), &a).status, PASS);
}
#[test]
fn readback_failure_never_replays_an_accepted_ambiguous_move() {
    let (mut s, a) = setup();
    s.sys.no_effect = true;
    let r = request(1, TRIAL, 1);
    let outcome = s.run(&r, &a);
    assert_eq!(outcome.status, TIMEOUT);
    assert_eq!(s.sys.moved.len(), 1);
    assert_eq!(s.sys.destroyed.len(), 1);
    assert_ne!(s.run(&r, &a).status, PASS);
    assert_eq!(s.sys.moved.len(), 1);
    assert_ne!(s.run(&request(1, HEALTH, 2), &a).status, PASS);
}
#[test]
fn changed_ax_object_or_process_birth_prevents_restoring_a_reused_window_number() {
    for change_birth in [false, true] {
        let (mut s, a) = setup();
        assert_eq!(s.run(&request(1, TRIAL, 1), &a).status, PASS);
        s.run(&request(1, HIDE, 2), &a);
        let before = s.sys.moved.len();
        let t = s.sys.windows.get_mut(&1).unwrap();
        if change_birth {
            t.0.birth += 1;
        } else {
            t.2 += 1;
        }
        assert_ne!(s.run(&request(1, RESTORE, 3), &a).status, PASS);
        assert_eq!(s.sys.moved.len(), before);
        // A changed AX reference is unresolved ownership of the same process;
        // a different process birth proves the original lifetime has ended.
        assert_eq!(s.owned.len(), if change_birth { 0 } else { 1 });
        assert_eq!(s.slots.len(), 1);
    }
}
#[test]
fn bystander_in_parking_space_prevents_writes_and_destruction() {
    let (mut s, a) = setup();
    s.run(&request(1, TRIAL, 1), &a);
    s.run(&request(1, HIDE, 2), &a);
    s.sys.bystander = true;
    let n = s.sys.moved.len();
    assert_ne!(s.run(&request(1, RESTORE, 3), &a).status, PASS);
    assert_eq!(s.sys.moved.len(), n);
    assert_eq!(s.sys.destroyed.len(), 1);
    assert_eq!(s.run(&request(1, HEALTH, 4), &a).status, UNKNOWN);
}
#[test]
fn minimized_changes_takeover_and_connection_loss_do_not_authorize_a_move() {
    for case in 0..4 {
        let (mut s, a) = setup();
        s.run(&request(1, TRIAL, 1), &a);
        let n = s.sys.moved.len();
        match case {
            0 => s.sys.windows.get_mut(&1).unwrap().3 = true,
            1 => s.sys.switch_topology = true,
            2 => s.sys.connection += 1,
            _ => a.ok.set(false),
        }
        assert_ne!(s.run(&request(1, HIDE, 2), &a).status, PASS);
        assert_eq!(s.sys.moved.len(), n);
    }
}

#[test]
fn repeatedly_confirmed_slow_moves_remain_healthy_and_return_the_original_windows() {
    for late_ack in [false, true] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        let originals = state.sys.windows.clone();
        let began = state.sys.now();
        for (index, operation) in [HIDE, SHOW, HIDE, SHOW, HIDE, SHOW, HIDE].into_iter().enumerate() {
            state.sys.move_read_probe = Some(if late_ack {
                MoveReadProbe { missing_forward_for: Duration::from_millis(48), ..Default::default() }
            } else {
                MoveReadProbe {
                    see_costs: RefCell::new(VecDeque::from([Duration::from_millis(48)])),
                    fault_on_see: Some((1, Why::AXCannotComplete)), ..Default::default()
                }
            });
            let writes = state.sys.moved.len();
            let result = state.run(&request(1, operation, index as u8 + 2), &guard);
            let probe = state.sys.move_read_probe.as_ref().unwrap();
            assert_eq!(result.status, PASS, "step {index}, late acknowledgement {late_ack}");
            assert_eq!(probe.see_calls.get(), if late_ack { 4 } else { 5 },
                "every successful move still completes both original-window views after the temporary miss");
            assert!(state.sys.now() - probe.began.get().unwrap() >= Duration::from_millis(48));
            assert_eq!(state.sys.moved.len(), writes + 1, "a completed move is never resent");
            assert!(!state.failed, "confirmed slow operations do not accumulate a permanent failure");
            assert_eq!(state.run(&request(1, HEALTH, index as u8 + 32), &guard).status, PASS);
            assert_eq!(state.sys.moved.len(), writes + 1, "fresh health observation never writes a window");
        }
        assert!(state.sys.now() - began < Duration::from_secs(60));
        assert_eq!(state.owned.len(), 1, "the last successfully hidden original still needs a real return");
        let writes = state.sys.moved.len();
        state.sys.move_read_probe = Some(MoveReadProbe::default());
        let result = state.run(&launch_request(RELEASE_SPACES), &guard);
        assert_eq!((result.status, result.owned), (PASS, 0));
        assert_eq!(state.sys.moved.len(), writes + 1);
        assert_eq!(state.sys.windows, originals);
        assert_eq!(state.sys.spaces, Rows::from([10]));
        assert!(state.owned.is_empty() && state.slots.is_empty() && !state.failed);
    }
}
#[test]
fn source_drift_is_refused_before_creator_or_window_operations() {
    let (mut s, a) = setup();
    let mut r = request(1, TRIAL, 1);
    r.frame.width += 10.;
    assert_ne!(s.run(&r, &a).status, PASS);
    assert!(s.sys.moved.is_empty());
    assert_eq!(s.sys.next, 100);
}

#[test]
fn repeated_input_id_does_not_submit_a_second_window_action() {
    let (mut s, a) = setup();
    s.run(&request(1, TRIAL, 1), &a);
    let r = request(1, HIDE, 2);
    assert_eq!(s.run(&r, &a).status, PASS);
    let before = s.sys.moved.len();
    assert_ne!(s.run(&r, &a).status, PASS);
    assert_eq!(s.sys.moved.len(), before);
    assert_eq!(s.run(&request(1, RESTORE, 3), &a).status, PASS);
}

#[test]
fn passive_worker_tick_freezes_after_external_change_and_never_dispatches_recovery() {
    let (mut s, a) = setup();
    s.run(&request(1, TRIAL, 1), &a);
    s.run(&request(1, HIDE, 2), &a);
    let writes = s.sys.moved.len();
    s.sys.windows.get_mut(&1).unwrap().1 = 10;
    s.observe_health();
    assert!(s.failed);
    assert_eq!(s.sys.moved.len(), writes);
    assert_ne!(s.run(&request(2, HIDE, 3), &a).status, PASS);
    assert_eq!(s.run(&request(1, RESTORE, 4), &a).status, PASS);
    assert_eq!(s.sys.moved.len(), writes);
    assert!(s.slots.is_empty());
}

#[test]
fn passive_health_budget_excludes_unrelated_slots_and_visible_bindings() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    let mut other = request(2, HIDE, 3);
    other.group = [9; 16];
    assert_eq!(state.run(&other, &guard).status, PASS);
    assert_eq!(state.run(&request(3, READBACK, 4), &guard).status, PASS);
    let selected = state.sys.windows[&1].0;
    let visible = state.sys.windows[&3].0;
    state.sys.departure_read_costs = BTreeMap::from([
        (1, Duration::from_millis(20)), (2, Duration::from_secs(1)), (3, Duration::from_secs(1))]);
    state.sys.departure_observations.borrow_mut().clear();
    state.sys.return_binding_observations.set(0);
    let writes = state.sys.moved.len();
    let started = state.sys.now();
    state.observe_health();
    assert!(!state.failed);
    assert_eq!(state.sys.now() - started, Duration::from_millis(20));
    assert_eq!(state.sys.departure_observations.borrow().as_slice(), &[selected]);
    assert_eq!(state.sys.return_binding_observations.get(), 2, "the selected original still receives its full paired read");
    assert_eq!(state.owned.len(), 2);
    assert!(state.visible.contains_key(&visible));
    assert_eq!(state.sys.moved.len(), writes);
}

#[test]
fn passive_health_reaps_its_slot_and_still_rejects_a_replaced_occupant() {
    for replaced in [false, true] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        assert_eq!(state.run(&request(2, HIDE, 3), &guard).status, PASS);
        let selected = state.sys.windows[&1].0;
        let departed = state.sys.windows[&2].0;
        if replaced { state.sys.windows.get_mut(&2).unwrap().0.birth += 1; }
        else { state.sys.windows.remove(&2); }
        state.sys.departure_observations.borrow_mut().clear();
        let writes = state.sys.moved.len();
        state.observe_health();
        assert_eq!(state.sys.departure_observations.borrow().as_slice(), &[selected, departed]);
        assert!(!state.owned.contains_key(&departed));
        assert!(state.owned.contains_key(&selected));
        assert_eq!(state.failed, replaced, "a replacement left in the same Space remains an unowned occupant");
        assert_eq!(state.sys.moved.len(), writes);
    }
}

#[test]
fn passive_health_never_reaps_an_unavailable_departure_read() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    assert_eq!(state.run(&request(2, HIDE, 3), &guard).status, PASS);
    let originals: Vec<_> = state.owned.values().map(|bound| (bound.lease.window, bound.witness)).collect();
    state.sys.unavailable_departures = BTreeSet::from([1, 2]);
    state.sys.departure_observations.borrow_mut().clear();
    let writes = state.sys.moved.len();
    state.observe_health();
    assert!(!state.failed, "the subsequent complete original-window health read remains required");
    assert_eq!(state.sys.departure_observations.borrow().len(), 2);
    for (window, witness) in originals { assert_eq!(state.owned[&window].witness, witness); }
    assert_eq!(state.sys.moved.len(), writes);
}

#[test]
fn passive_health_ends_a_departed_selection_without_reading_or_rebinding_another_window() {
    for replaced in [false, true] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        let mut other = request(2, HIDE, 3);
        other.group = [9; 16];
        assert_eq!(state.run(&other, &guard).status, PASS);
        let selected = state.sys.windows[&1].0;
        let remaining = state.sys.windows[&2].0;
        if replaced { state.sys.windows.get_mut(&1).unwrap().0.birth += 1; }
        else { state.sys.windows.remove(&1); }
        state.sys.departure_observations.borrow_mut().clear();
        state.sys.minimized_observations.set(0);
        state.sys.return_binding_observations.set(0);
        let writes = state.sys.moved.len();
        state.observe_health();
        assert!(!state.owned.contains_key(&selected));
        assert!(state.owned.contains_key(&remaining));
        assert_eq!(state.sys.departure_observations.borrow().as_slice(), &[selected]);
        assert_eq!(state.sys.minimized_observations.get(), 0);
        assert_eq!(state.sys.return_binding_observations.get(), 0, "no complete sample is claimed for another or replacement window");
        assert_eq!(state.sys.moved.len(), writes);
    }
}

#[test]
fn passive_health_slot_preparation_still_spends_the_original_deadline() {
    for slow_window in [1, 2] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        assert_eq!(state.run(&request(2, HIDE, 3), &guard).status, PASS);
        state.sys.departure_read_costs.insert(slow_window, Duration::from_millis(700));
        state.sys.minimized_observations.set(0);
        let writes = state.sys.moved.len();
        let destroyed = state.sys.destroyed.len();
        let started = state.sys.now();
        state.observe_health();
        assert_eq!(state.sys.now() - started, Duration::from_millis(700));
        assert!(!state.failed && state.pending_health && state.owned.len() == 2,
            "an expired preparation grants neither a fresh budget nor a healthy owner");
        assert_eq!(state.sys.minimized_observations.get(), 0);
        assert_eq!(state.sys.moved.len(), writes);
        assert_eq!(state.sys.destroyed.len(), destroyed);
        assert_eq!(state.next_tick, Some(state.sys.now() + Duration::from_millis(350)));
        let departures = state.sys.departure_observations.borrow().len();
        state.observe_health();
        assert_eq!(state.sys.departure_observations.borrow().len(), departures, "a late tick is not immediately due again");

        state.sys.departure_read_costs.clear();
        let probe = state.run(&request(1, PROBE, 4), &guard);
        assert_eq!((probe.status, probe.flags & HEALTHY), (UNKNOWN, 0));
        state.sys.advance(Duration::from_millis(350));
        state.observe_health();
        assert!(!state.failed && state.pending_health, "one later passive member cannot prove the whole owner");
        state.sys.return_binding_observations.set(0);
        let health = state.run(&request(1, HEALTH, 5), &guard);
        assert_eq!((health.status, health.flags & HEALTHY), (PASS, HEALTHY));
        assert_eq!(state.sys.return_binding_observations.get(), 4, "both original windows require their complete pairs");
        assert!(!state.pending_health && !state.failed);
        assert_eq!((state.sys.moved.len(), state.sys.destroyed.len()), (writes, destroyed));
    }
}

#[test]
fn passive_health_defers_a_late_complete_view_but_not_a_late_native_fault() {
    for fault in [None, Some(Why::Identity), Some(Why::Readback)] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        let original = state.owned.values().next().unwrap().witness;
        let writes = state.sys.moved.len();
        let destroys = state.sys.destroyed.len();
        state.sys.departure_read_costs.insert(1, Duration::from_millis(640));
        state.sys.surface_read_cost = Duration::from_millis(20);
        state.sys.document_read_error = fault;
        let began = state.sys.now();
        state.observe_health();
        assert!(state.sys.now() - began > AX_OBSERVATION_BUDGET);
        assert_eq!(state.pending_health, fault.is_none());
        assert_eq!(state.failed, fault.is_some(), "actual identity/readback faults are not merely a passive timeout");
        assert_eq!(state.owned.values().next().unwrap().witness, original);
        assert_eq!((state.sys.moved.len(), state.sys.destroyed.len()), (writes, destroys));
    }
}

#[test]
fn every_normal_visibility_write_reproves_all_pending_originals_before_dispatch() {
    for operation in [HIDE, HIDE_MINIMIZED, SHOW] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        assert_eq!(state.run(&request(2, HIDE, 3), &guard).status, PASS);
        state.sys.departure_read_costs.insert(1, Duration::from_millis(700));
        state.observe_health();
        assert!(state.pending_health && !state.failed);
        state.sys.departure_read_costs.clear();
        // A different original object becomes invalid after the deferred read.
        // The requested target alone still has its unchanged physical state.
        state.sys.windows.get_mut(&2).unwrap().2 += 1;
        let writes = state.sys.moved.len();
        let destroys = state.sys.destroyed.len();
        let result = state.run(&request(if operation == SHOW { 1 } else { 3 }, operation, 4), &guard);
        assert_eq!((result.status, result.detail), (UNKNOWN, Why::Identity as u32), "operation {operation}");
        assert!(state.failed && state.pending_health && state.owned.len() == 2);
        assert_eq!((state.sys.moved.len(), state.sys.destroyed.len()), (writes, destroys));
        assert!(state.sys.minimize_writes.is_empty());
    }
}

#[test]
fn a_normal_request_completes_pending_health_on_all_originals_before_its_own_write_proof() {
    for (unavailable, operation) in [(false, HIDE), (false, SHOW), (true, HEALTH), (true, HIDE), (true, SHOW)] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        assert_eq!(state.run(&request(2, HIDE, 3), &guard).status, PASS);
        if unavailable {
            // One absent AX reply must release the worker immediately, leaving
            // the complete proof to the next fresh command.
            state.sys.cannot_complete_minimized_reads.set(1);
            state.sys.cannot_complete_read_cost = Duration::from_millis(300);
            state.sys.surface_read_cost = Duration::from_millis(400);
        } else {
            state.sys.departure_read_costs.insert(1, Duration::from_millis(700));
        }
        let observed_at = state.sys.now();
        state.observe_health();
        assert!(state.pending_health && !state.failed);
        if unavailable { assert_eq!(state.sys.now() - observed_at, Duration::from_millis(300)); }
        state.sys.departure_read_costs.clear();
        state.sys.cannot_complete_read_cost = Duration::ZERO;
        state.sys.surface_read_cost = Duration::ZERO;
        state.sys.bound_reads.borrow_mut().clear();
        let originals: Vec<_> = state.owned.keys().copied().flat_map(|window| [window, window]).collect();
        let writes = state.sys.moved.len();
        let target = if operation == SHOW { 1 } else { 3 };
        let result = state.run(&request(target, operation, 4), &guard);
        assert_eq!(result.status, PASS);
        assert!(!state.pending_health && !state.failed);
        if operation == HEALTH {
            assert_eq!(result.flags & HEALTHY, HEALTHY);
            assert_eq!(*state.sys.bound_reads.borrow(), originals,
                "the Host's next HEALTH must prove every retained original, not replay the passive miss");
            assert_eq!(state.sys.moved.len(), writes);
            continue;
        }
        let before_move = &state.sys.bound_reads_before_move;
        assert!(before_move.starts_with(&originals),
            "whole-owner pairs must precede the setter: operation {operation}, actual {before_move:?}, expected prefix {originals:?}");
        let target_reads = &before_move[originals.len()..];
        assert!(target_reads.len() >= 2 && target_reads.iter().all(|window| *window == state.sys.windows[&target].0),
            "the target still requires its own original-window pair before the setter: {target_reads:?}");
        assert_eq!(state.sys.moved.len(), writes + 1);
        assert_eq!(state.sys.windows[&target].1 == 10, operation == SHOW);
    }
}

#[test]
fn a_pending_write_uses_the_original_command_budget_before_any_setter() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    state.sys.departure_read_costs.insert(1, Duration::from_millis(700));
    state.observe_health();
    assert!(state.pending_health && !state.failed);
    state.sys.departure_read_costs.insert(1, AX_UNAVAILABLE_RECOVERY_BUDGET);
    state.sys.cannot_complete_minimized_reads.set(1);
    state.sys.minimized_observations.set(0);
    let writes = state.sys.moved.len();
    let began = state.sys.now();
    let result = state.run(&request(2, HIDE, 3), &guard);
    assert_eq!((result.status, result.detail), (UNKNOWN, Why::AXCannotComplete as u32));
    assert_eq!(state.sys.now() - began, AX_UNAVAILABLE_RECOVERY_BUDGET);
    assert_eq!(state.sys.minimized_observations.get(), 1, "preparation does not renew the request's health budget");
    assert!(state.failed && state.pending_health);
    assert_eq!(state.sys.moved.len(), writes);
}

#[test]
fn pending_health_keeps_exact_readback_and_recovery_available_without_claiming_whole_health() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    assert_eq!(state.run(&request(2, HIDE, 3), &guard).status, PASS);
    state.sys.departure_read_costs.insert(1, Duration::from_millis(700));
    state.observe_health();
    assert!(state.pending_health && !state.failed);
    state.sys.departure_read_costs.clear();
    let read = state.run(&request(1, READBACK, 4), &guard);
    assert_eq!(read.status, PASS);
    assert_eq!(read.flags & (HEALTHY | HIDDEN | AX_VALID | CG_VALID | MEMBERSHIP_VALID),
        HIDDEN | AX_VALID | CG_VALID | MEMBERSHIP_VALID);
    assert!(state.pending_health);
    assert_eq!(state.run(&request(1, RESTORE, 5), &guard).status, PASS);
    assert!(state.pending_health && state.owned.len() == 1);
    assert_eq!(state.run(&launch_request(RELEASE_SPACES), &guard).status, PASS);
    assert!(state.owned.is_empty() && state.slots.is_empty() && !state.failed);
    assert_eq!((state.sys.windows[&1].1, state.sys.windows[&2].1), (10, 10));
}

#[test]
fn passive_ax_unavailability_keeps_the_original_without_waiting_or_resampling() {
    for read_cost in [Duration::ZERO, Duration::from_millis(300)] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        let window = state.sys.windows[&1].0;
        let witness = state.owned[&window].witness;
        let writes = state.sys.moved.len();
        state.sys.minimized_observations.set(0);
        state.sys.cannot_complete_minimized_reads.set(2);
        state.sys.cannot_complete_read_cost = read_cost;
        let started = state.sys.now();
        state.observe_health();
        assert!(!state.failed && state.pending_health);
        assert_eq!(state.sys.now() - started, read_cost, "only the actual native read consumes time");
        assert_eq!(state.sys.minimized_observations.get(), 1);
        assert_eq!(state.sys.cannot_complete_minimized_reads.get(), 1, "no recovery sampling inside this tick");
        assert_eq!(state.next_tick, Some(state.sys.now() + Duration::from_millis(350)));
        state.observe_health();
        assert_eq!(state.sys.minimized_observations.get(), 1, "an unavailable tick is not immediately due again");
        assert_eq!(state.owned[&window].witness, witness);
        assert_eq!(state.sys.moved.len(), writes);
        assert!(state.sys.minimize_writes.is_empty());
    }
}

#[test]
fn persistent_ax_unavailability_defers_passive_health_but_cannot_pass_a_fresh_command() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    let writes = state.sys.moved.len();
    let window = state.sys.windows[&1].0;
    state.sys.cannot_complete_minimized_reads.set(u32::MAX);
    state.sys.cannot_complete_read_cost = Duration::from_millis(250);
    let start = state.sys.now();
    state.observe_health();
    assert!(!state.failed && state.pending_health && state.owned.contains_key(&window));
    assert_eq!(state.sys.now().duration_since(start), Duration::from_millis(250));
    assert_eq!(state.sys.moved.len(), writes);
    let probe = state.run(&request(1, PROBE, 3), &guard);
    assert_eq!((probe.status, probe.flags & HEALTHY), (UNKNOWN, 0));
    // This fresh explicit request still cannot observe the original. It fails
    // its own proof and retains the old owner's recovery obligation.
    let health = state.run(&request(1, HEALTH, 4), &guard);
    assert_eq!((health.status, health.detail, health.flags & HEALTHY),
        (UNKNOWN, Why::AXCannotComplete as u32, 0));
    assert!(state.failed && state.pending_health && state.owned.contains_key(&window));
    assert_eq!(state.sys.moved.len(), writes);
    state.sys.cannot_complete_minimized_reads.set(0);
    assert_eq!(state.run(&launch_request(RELEASE_SPACES), &guard).status, PASS);
    assert!(state.owned.is_empty() && state.slots.is_empty());
    assert_eq!(state.sys.windows[&1].1, 10);
}

#[test]
fn a_positive_bad_health_observation_stops_after_an_earlier_deferred_tick() {
    for unavailable in [0, 1] {
        for changed in 0..3 {
            let (mut state, guard) = setup();
            assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
            assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
            let writes = state.sys.moved.len();
            state.sys.minimized_observations.set(0);
            state.sys.cannot_complete_minimized_reads.set(unavailable);
            state.sys.cannot_complete_read_cost = Duration::from_millis(300);
            if unavailable > 0 {
                state.observe_health();
                assert!(!state.failed && state.pending_health);
                assert_eq!(state.sys.minimized_observations.get(), 1);
                state.sys.advance(Duration::from_millis(350));
            }
            match changed {
                0 => state.sys.confirmed_document_minimized = true,
                1 => state.sys.windows.get_mut(&1).unwrap().2 += 1,
                _ => state.sys.windows.get_mut(&1).unwrap().1 = 10,
            }
            let start = state.sys.now();
            state.observe_health();
            assert!(state.failed, "positive minimization, replacement and escaped membership are not a transient read");
            assert_eq!(state.sys.minimized_observations.get(), unavailable + 1);
            assert!(state.sys.now().duration_since(start) < Duration::from_millis(650));
            assert_eq!(state.sys.moved.len(), writes);
        }
    }
}

#[test]
fn command_health_only_retries_absent_ax_and_reproves_every_original_lease() {
    for unavailable in [0, 1, 2] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        assert_eq!(state.run(&request(2, HIDE, 3), &guard).status, PASS);
        let originals: Vec<_> = state.owned.values().map(|b| (b.lease, b.witness)).collect();
        let writes = state.sys.moved.len();
        let destroys = state.sys.destroyed.len();
        state.sys.minimized_observations.set(0);
        state.sys.return_binding_observations.set(0);
        state.sys.cannot_complete_minimized_reads.set(unavailable);
        state.sys.cannot_complete_read_cost = Duration::from_millis(230);
        let result = state.run(&request(1, HEALTH, 4), &guard);
        assert_eq!((result.status, result.detail, result.flags & HEALTHY), (PASS, Why::Health as u32, HEALTHY));
        assert_eq!(state.sys.minimized_observations.get(), unavailable + if unavailable == 0 { 2 } else { 4 });
        assert_eq!(state.sys.return_binding_observations.get(), if unavailable == 0 { 4 } else { 8 });
        assert_eq!(state.owned.values().map(|b| (b.lease, b.witness)).collect::<Vec<_>>(), originals);
        assert!(!state.failed && state.sys.minimize_writes.is_empty());
        assert_eq!((state.sys.moved.len(), state.sys.destroyed.len()), (writes, destroys));
    }
}

fn two_parked_groups() -> (State<Fake>, Guard) {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    let mut other = request(2, HIDE, 3);
    other.group = [9; 16];
    assert_eq!(state.run(&other, &guard).status, PASS);
    assert_eq!(state.slots.len(), 2);
    state.sys.inventory_reads.set(0);
    (state, guard)
}

#[test]
fn command_health_observes_all_parked_groups_in_one_inventory_per_complete_pass() {
    for unavailable in [0, 1] {
        let (mut state, guard) = two_parked_groups();
        state.sys.cannot_complete_minimized_reads.set(unavailable);
        let writes = state.sys.moved.len();
        assert_eq!(state.run(&request(1, HEALTH, 4), &guard).status, PASS);
        assert_eq!(state.sys.inventory_reads.get(), if unavailable == 0 { 1 } else { 2 });
        assert_eq!(state.sys.moved.len(), writes);
    }
}

#[test]
fn health_rejects_disjoint_inventories_and_changed_recovery_inventory_without_losing_leases() {
    for recovering in [false, true] {
        let (mut state, guard) = two_parked_groups();
        let ids: Vec<_> = state.slots.values().map(|s| s.id).collect();
        let original: Vec<_> = state.owned.values().map(|b| (b.lease, b.witness)).collect();
        let counts = (state.sys.moved.len(), state.sys.destroyed.len());
        let snapshots = if recovering {
            state.sys.cannot_complete_minimized_reads.set(1);
            // Both samples name both parking Spaces. A changed inventory must
            // still prevent two otherwise equal recovery proofs from matching.
            [vec![10, ids[0], ids[1]], vec![10, ids[0], ids[1], 999]]
        } else {
            // Two successive inventories each containing a different parking
            // Space must never be combined into a single successful check.
            [vec![10, ids[0]], vec![10, ids[1]]]
        };
        state.sys.inventory_snapshots.replace(VecDeque::from(snapshots));
        let result = state.run(&request(1, HEALTH, 4), &guard);
        let reason = if recovering { Why::Readback } else { Why::Membership };
        assert_eq!((result.status, result.detail), (UNKNOWN, reason as u32));
        assert_eq!(state.sys.inventory_reads.get(), if recovering { 2 } else { 1 });
        assert_eq!(state.owned.values().map(|b| (b.lease, b.witness)).collect::<Vec<_>>(), original);
        assert_eq!(state.slots.values().map(|s| s.id).collect::<Vec<_>>(), ids);
        assert_eq!((state.sys.moved.len(), state.sys.destroyed.len()), counts);
        assert!(state.failed);
    }
}

#[test]
fn command_health_does_not_restart_its_budget_after_preparation_or_a_slow_read() {
    for preparation in [false, true] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        state.sys.cannot_complete_minimized_reads.set(1);
        if preparation { state.sys.departure_read_costs.insert(1, AX_UNAVAILABLE_RECOVERY_BUDGET); }
        else { state.sys.cannot_complete_read_cost = AX_UNAVAILABLE_RECOVERY_BUDGET; }
        state.sys.minimized_observations.set(0);
        let started = state.sys.now();
        let writes = state.sys.moved.len();
        let result = state.run(&request(1, HEALTH, 3), &guard);
        assert_eq!((result.status, result.detail), (UNKNOWN, Why::AXCannotComplete as u32));
        assert_eq!(state.sys.now() - started, AX_UNAVAILABLE_RECOVERY_BUDGET);
        assert_eq!(state.sys.minimized_observations.get(), 1, "no new full sample after the original deadline");
        assert!(state.failed && state.owned.len() == 1);
        assert_eq!(state.sys.moved.len(), writes);
    }
}

#[test]
fn command_health_persistent_transport_failure_preserves_restore_only_and_original_leases() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    let originals: Vec<_> = state.owned.values().map(|b| (b.lease, b.witness)).collect();
    state.sys.cannot_complete_minimized_reads.set(u32::MAX);
    let writes = state.sys.moved.len();
    let started = state.sys.now();
    let result = state.run(&request(1, HEALTH, 3), &guard);
    assert_eq!((result.status, result.detail), (UNKNOWN, Why::AXCannotComplete as u32));
    assert_eq!(state.sys.now() - started, AX_UNAVAILABLE_RECOVERY_BUDGET);
    assert_eq!(state.owned.values().map(|b| (b.lease, b.witness)).collect::<Vec<_>>(), originals);
    state.sys.cannot_complete_minimized_reads.set(0);
    let result = state.run(&request(1, HEALTH, 4), &guard);
    assert_eq!((result.status, result.detail), (UNKNOWN, Why::RestoreFirst as u32));
    assert!(state.failed);
    assert_eq!(state.sys.moved.len(), writes);
    assert_eq!(state.run(&request(1, RESTORE, 5), &guard).status, PASS);
    assert!(state.owned.is_empty() && state.slots.is_empty());
}

#[test]
fn command_health_cannot_accept_two_complete_proofs_that_overrun_the_same_budget() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    state.sys.cannot_complete_minimized_reads.set(1);
    state.sys.cannot_complete_read_cost = Duration::from_millis(300);
    state.sys.surface_read_cost = Duration::from_millis(175);
    state.sys.return_binding_observations.set(0);
    let writes = state.sys.moved.len();
    let started = state.sys.now();
    let result = state.run(&request(1, HEALTH, 3), &guard);
    assert_eq!((result.status, result.detail), (UNKNOWN, Why::AXCannotComplete as u32));
    assert_eq!(state.sys.return_binding_observations.get(), 4);
    assert_eq!(state.sys.now() - started, Duration::from_millis(1008));
    assert!(state.failed && state.owned.len() == 1);
    assert_eq!(state.sys.moved.len(), writes);
}

#[test]
fn command_health_never_retries_positive_minimization_or_identity_membership_and_foreign_changes() {
    for unavailable in [0, 1] {
        for change in 0..5 {
            let (mut state, guard) = setup();
            assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
            assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
            state.sys.cannot_complete_minimized_reads.set(unavailable);
            state.sys.minimized_observations.set(0);
            let why = match change {
                0 => { state.sys.confirmed_document_minimized = true; Why::MinimizedOrAX }
                1 => { state.sys.windows.get_mut(&1).unwrap().2 += 1; Why::Identity }
                2 => { state.sys.windows.get_mut(&1).unwrap().1 = 10; Why::Membership }
                3 => { state.sys.bystander = true; Why::NotEmpty }
                _ => { let sid = state.owned.values().next().unwrap().lease.slot; state.sys.spaces.remove(&state.slots[&sid].id); Why::Membership }
            };
            let writes = state.sys.moved.len();
            let result = state.run(&request(1, HEALTH, 3), &guard);
            assert_eq!((result.status, result.detail), (UNKNOWN, why as u32), "change {change}, unavailable {unavailable}");
            assert_eq!(state.sys.minimized_observations.get(), unavailable + 1);
            assert!(state.failed && state.owned.len() == 1);
            assert_eq!(state.sys.moved.len(), writes);
        }
    }
}

#[test]
fn command_health_requires_two_matching_whole_proofs_after_transport_recovery() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    let window = state.sys.windows[&1].0;
    let sid = state.slots[&state.owned[&window].lease.slot].id;
    state.sys.move_read_probe = Some(MoveReadProbe {
        began: Cell::new(Some(state.sys.now())), window: Cell::new(1), target: Cell::new(sid),
        changed_frame_on_see: Some(3), ..Default::default()
    });
    state.sys.cannot_complete_minimized_reads.set(1);
    let writes = state.sys.moved.len();
    let result = state.run(&request(1, HEALTH, 3), &guard);
    assert_eq!((result.status, result.detail), (UNKNOWN, Why::Readback as u32));
    assert_eq!(state.sys.move_read_probe.as_ref().unwrap().see_calls.get(), 4);
    assert!(state.failed && state.owned.len() == 1);
    assert_eq!(state.sys.moved.len(), writes);
}

#[test]
fn command_health_original_authority_can_expire_between_complete_recovery_proofs() {
    struct OriginalAuthority { allowed: Rc<Cell<bool>>, status: u32 }
    impl Authority for OriginalAuthority {
        fn active(&self) -> Check<()> { self.observation() }
        fn observation(&self) -> Check<()> {
            if self.allowed.get() { Ok(()) } else { Err(Fault(self.status, Why::Stale)) }
        }
    }
    for status in [CANCELLED, TIMEOUT] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        let allowed = Rc::new(Cell::new(true));
        let window = state.sys.windows[&1].0;
        let sid = state.slots[&state.owned[&window].lease.slot].id;
        state.sys.move_read_probe = Some(MoveReadProbe {
            began: Cell::new(Some(state.sys.now())), window: Cell::new(1), target: Cell::new(sid),
            revoke_on_see: Some((3, allowed.clone())), ..Default::default()
        });
        state.sys.cannot_complete_minimized_reads.set(1);
        let writes = state.sys.moved.len();
        let result = state.run(&request(1, HEALTH, 3), &OriginalAuthority { allowed, status });
        assert_eq!((result.status, result.detail), (status, Why::Stale as u32));
        assert!(state.failed && state.owned.len() == 1);
        assert_eq!(state.sys.moved.len(), writes);
    }
}

#[test]
fn return_reobserves_an_unavailable_sample_but_never_accepts_a_replaced_original_witness() {
    for replaced in [false, true] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        let window = state.sys.windows[&1].0;
        let original_witness = state.owned[&window].witness;
        state.sys.unavailable_first_return_read = true;
        state.sys.replace_fixture_on_return = replaced;
        let writes = state.sys.moved.len();
        let result = state.run(&request(1, SHOW, 3), &guard);
        assert_eq!(state.sys.moved.len(), writes + 1, "observation retry must not repeat the move");
        if replaced {
            assert_eq!((result.status, result.detail), (UNKNOWN, Why::Identity as u32));
            assert_eq!(state.owned[&window].witness, original_witness);
            assert!(state.failed && !state.slots.is_empty());
        } else {
            assert_eq!(result.status, PASS);
            assert!(state.owned.is_empty() && state.slots.is_empty());
            assert!(!state.failed);
        }
    }
}

#[test]
fn return_reobserves_ax_transport_once_then_requires_two_complete_samples() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    state.sys.cannot_complete_return_reads = 1;
    let writes = state.sys.moved.len();
    let began = state.sys.now();
    let result = state.run(&request(1, SHOW, 3), &guard);
    assert_eq!(result.status, PASS);
    assert_eq!(state.sys.moved.len(), writes + 1, "an absent AX response never resends the move");
    assert_eq!(state.sys.return_binding_observations.get(), 5,
        "one absent binding read followed by two complete views, each with two positive binding reads");
    assert!(state.sys.now() - began < DEADLINE);
    assert!(state.owned.is_empty() && state.slots.is_empty() && !state.failed);
}

#[test]
fn return_identity_replacement_is_not_masked_by_pending_ax_transport_failure() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    let window = state.sys.windows[&1].0;
    let original = state.owned[&window].witness;
    state.sys.cannot_complete_return_reads = 1;
    state.sys.replace_fixture_on_return = true;
    let writes = state.sys.moved.len();
    let destroyed = state.sys.destroyed.len();
    let result = state.run(&request(1, SHOW, 3), &guard);
    assert_eq!((result.status, result.detail), (UNKNOWN, Why::Identity as u32));
    assert_eq!(state.sys.moved.len(), writes + 1);
    assert_eq!(state.sys.return_binding_observations.get(), 1, "a positive replacement stops immediately");
    assert_eq!(state.sys.pending_cannot_complete_return_reads.get(), 1);
    assert_eq!(state.owned[&window].witness, original);
    assert_eq!(state.sys.destroyed.len(), destroyed);
    assert!(state.failed && !state.slots.is_empty());
}

#[test]
fn return_ax_transport_exhaustion_keeps_the_lease_and_original_deadline() {
    // A real 150 ms messaging timeout can already consume the entire 120 ms
    // acknowledgement budget. That case must fail without granting a reread.
    for cost in [Duration::ZERO, Duration::from_millis(150)] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        let window = state.sys.windows[&1].0;
        let original = state.owned[&window].witness;
        state.sys.cannot_complete_return_reads = u32::MAX;
        state.sys.return_binding_read_cost = cost;
        let writes = state.sys.moved.len();
        let destroyed = state.sys.destroyed.len();
        let began = state.sys.now();
        let result = state.run(&request(1, SHOW, 3), &guard);
        assert_eq!((result.status, result.detail), (TIMEOUT, Why::Uncertain as u32));
        assert_eq!(state.sys.now() - began, DEADLINE.max(cost), "no fresh budget starts after the AX miss");
        if cost >= DEADLINE { assert_eq!(state.sys.return_binding_observations.get(), 1); }
        assert_eq!(state.sys.moved.len(), writes + 1);
        assert_eq!(state.owned[&window].witness, original);
        assert_eq!(state.owned[&window].pending_target.get(), Some(10));
        assert_eq!(state.sys.destroyed.len(), destroyed);
        assert!(state.failed && !state.slots.is_empty());
    }
}

fn move_probe_fixture(hidden: bool, probe: MoveReadProbe) -> (State<Fake>, Guard) {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    if !hidden { assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS); }
    state.sys.move_read_probe = Some(probe);
    (state, guard)
}

fn assert_pending_return(state: &State<Fake>, original: (Lease, u64), writes: usize, destroyed: usize) {
    assert_pending_move(state, original, original.0.slot.home.id, writes, destroyed);
    assert!(state.failed);
}

fn assert_pending_move(state: &State<Fake>, original: (Lease, u64), target: u64, writes: usize, destroyed: usize) {
    let bound = &state.owned[&original.0.window];
    assert_eq!(bound.lease, original.0);
    assert_eq!(bound.witness, original.1);
    assert_eq!(bound.pending_target.get(), Some(target));
    assert_eq!(state.sys.moved.len(), writes + 1, "confirmation never resends the move");
    assert_eq!(state.sys.destroyed.len(), destroyed, "uncertain proof cannot destroy the retained Space");
    assert!(!state.slots.is_empty());
}

#[test]
fn move_ack_and_two_complete_positive_views_need_no_retry_wait() {
    for hidden in [false, true] {
        for ack_ms in [0, 100, 120, 180, 300] {
            let (mut state, guard) = move_probe_fixture(hidden, MoveReadProbe {
                ack_forward_cost: Duration::from_millis(ack_ms),
                see_costs: RefCell::new(VecDeque::from([Duration::from_millis(84); 4])),
                ..Default::default()
            });
            let writes = state.sys.moved.len();
            let result = state.run(&request(1, if hidden { HIDE } else { SHOW }, 3), &guard);
            let probe = state.sys.move_read_probe.as_ref().unwrap();
            assert_eq!(result.status, PASS, "membership ACK and both full original-AX views remain independently verified");
            assert_eq!(probe.see_calls.get(), 4);
            assert_eq!(state.sys.now() - probe.began.get().unwrap(), Duration::from_millis(ack_ms + 336),
                "both independent positive views run without an artificial scheduling interval");
            assert_eq!(state.sys.moved.len(), writes + 1);
            assert!(!state.failed);
            assert_eq!(state.owned.is_empty(), !hidden);
        }
    }
}

#[test]
fn two_positive_move_views_never_enter_the_retry_timer() {
    for hidden in [false, true] {
        let (mut state, guard) = move_probe_fixture(hidden, MoveReadProbe {
            // If the successful first view slept, this wake would exhaust the
            // total deadline despite the original window being fully readable.
            poll_wait_costs: RefCell::new(VecDeque::from([MOVE_CONFIRMATION_BUDGET])),
            ..Default::default()
        });
        let writes = state.sys.moved.len();
        let mut command = request(1, if hidden { HIDE } else { SHOW }, 3);
        if !hidden { command.frame.x = 12.0; } // SHOW must publish the measured frame, never this request hint.
        let result = state.run(&command, &guard);
        let probe = state.sys.move_read_probe.as_ref().unwrap();
        assert_eq!(result.status, PASS);
        assert_eq!(probe.see_calls.get(), 4, "both views independently read the original before and after membership");
        assert_eq!(probe.desktop_calls.get(), if hidden { 8 } else { 11 });
        assert_eq!([result.frame.x, result.frame.y, result.frame.width, result.frame.height],
            [0.0, 0.0, 100.0, 100.0],
            "ordinary HIDE and SHOW return the last complete original-window view");
        assert_eq!(probe.poll_wait_costs.borrow().len(), 1, "positive evidence does not schedule a retry");
        assert_eq!(state.sys.moved.len(), writes + 1);
        assert_eq!(state.owned.is_empty(), !hidden);
        assert!(!state.failed);
    }
}

#[test]
fn an_incomplete_move_view_pair_never_publishes_terminal_geometry() {
    for hidden in [false, true] {
        for geometry in [false, true] {
            let (mut state, guard) = move_probe_fixture(hidden, MoveReadProbe {
                fault_on_see: (!geometry).then_some((3, Why::Identity)),
                changed_frame_on_see: geometry.then_some(3),
                ..Default::default()
            });
            let writes = state.sys.moved.len();
            let result = state.run(&request(1, if hidden { HIDE } else { SHOW }, 3), &guard);
            assert_eq!((result.status, result.detail), (UNKNOWN, Why::Identity as u32));
            assert_eq!([result.frame.x, result.frame.y, result.frame.width, result.frame.height], [0.0; 4]);
            assert_eq!(state.sys.moved.len(), writes + 1, "a failed proof never resends the move");
            assert!(!state.owned.is_empty() && !state.slots.is_empty(), "the original remains recoverable");
        }
    }
}

#[test]
fn shown_terminal_geometry_requires_successful_parking_cleanup() {
    let (mut state, guard) = move_probe_fixture(false, MoveReadProbe {
        changed_scope_on_desktop: Some(9), // First cleanup scope, after both complete target views.
        ..Default::default()
    });
    let writes = state.sys.moved.len();
    let result = state.run(&request(1, SHOW, 3), &guard);
    assert_ne!(result.status, PASS);
    assert_eq!(state.sys.move_read_probe.as_ref().unwrap().see_calls.get(), 4);
    assert_eq!([result.frame.x, result.frame.y, result.frame.width, result.frame.height], [0.0; 4]);
    assert_eq!(state.sys.moved.len(), writes + 1);
    assert!(!state.slots.is_empty(), "a failed cleanup keeps its real outstanding Space obligation");
}

#[test]
fn restored_or_already_returned_members_keep_their_independent_readback() {
    for already_returned in [false, true] {
        let (mut state, guard) = move_probe_fixture(false, MoveReadProbe::default());
        let writes = state.sys.moved.len();
        if already_returned { state.sys.windows.get_mut(&1).unwrap().1 = 10; }
        let result = state.run(&request(1, if already_returned { SHOW } else { RESTORE }, 3), &guard);
        assert_eq!(result.status, PASS);
        assert_eq!([result.frame.x, result.frame.y, result.frame.width, result.frame.height], [0.0; 4]);
        assert_eq!(state.sys.moved.len(), writes + usize::from(!already_returned));
        assert!(state.owned.is_empty() && state.slots.is_empty());
    }
}

#[test]
fn an_overslept_membership_poll_reobserves_the_same_original_move() {
    for hidden in [false, true] {
        let (mut state, guard) = move_probe_fixture(hidden, MoveReadProbe {
            missing_forward_for: Duration::from_millis(20),
            poll_wait_costs: RefCell::new(VecDeque::from([Duration::from_millis(180)])),
            ..Default::default()
        });
        let writes = state.sys.moved.len();
        let result = state.run(&request(1, if hidden { HIDE } else { SHOW }, 3), &guard);
        let probe = state.sys.move_read_probe.as_ref().unwrap();
        assert_eq!(result.status, PASS, "a 4 ms poll waking at 180 ms does not prove the move failed");
        assert_eq!(state.sys.now() - probe.began.get().unwrap(), Duration::from_millis(180));
        assert_eq!(probe.desktop_calls.get(), if hidden { 9 } else { 12 },
            "retry reads a fresh scope before ACK and both views; SHOW also checks the empty slot before cleanup");
        assert_eq!(probe.see_calls.get(), 4, "both complete views retain their before/after original AX reads");
        assert_eq!(state.sys.moved.len(), writes + 1, "the original move is never resent");
        assert!(!state.failed);
        assert_eq!(state.owned.is_empty(), !hidden);
    }
}

#[test]
fn an_overslept_poll_cannot_renew_authority_or_the_original_confirmation_budget() {
    for failure in 0..5 {
        let allowed = Rc::new(Cell::new(true));
        let mut probe = MoveReadProbe {
            missing_forward_for: Duration::from_millis(20),
            poll_wait_costs: RefCell::new(VecDeque::from([Duration::from_millis(180)])),
            ..Default::default()
        };
        let (expected, reads) = match failure {
            0 => {
                probe.poll_wait_costs = RefCell::new(VecDeque::from([MOVE_CONFIRMATION_BUDGET]));
                ((TIMEOUT, Why::Uncertain), 0)
            }
            1 => { probe.revoke_on_desktop = Some((2, allowed.clone())); ((CANCELLED, Why::Stale), 0) }
            2 => { probe.changed_scope_on_desktop = Some(2); ((UNKNOWN, Why::Scope), 0) }
            3 => { probe.fault_on_see = Some((1, Why::Identity)); ((UNKNOWN, Why::Identity), 1) }
            _ => { probe.fault_on_see = Some((1, Why::AXCannotComplete)); ((TIMEOUT, Why::Uncertain), 1) }
        };
        let (mut state, _) = move_probe_fixture(false, probe);
        let window = state.sys.windows[&1].0;
        let original = (state.owned[&window].lease, state.owned[&window].witness);
        let writes = state.sys.moved.len();
        let destroyed = state.sys.destroyed.len();
        let result = state.run(&request(1, SHOW, 3), &MoveAuthority(allowed));
        let probe = state.sys.move_read_probe.as_ref().unwrap();
        assert_eq!((result.status, result.detail), (expected.0, expected.1 as u32), "delayed wake case {failure}");
        assert_eq!(probe.see_calls.get(), reads);
        if failure == 0 { assert_eq!(probe.desktop_calls.get(), 1, "the total deadline forbids another scope read"); }
        assert!(state.sys.now() - probe.began.get().unwrap() <= MOVE_CONFIRMATION_BUDGET);
        assert_pending_return(&state, original, writes, destroyed);
    }
}

#[test]
fn late_or_incomplete_move_ack_never_starts_full_confirmation() {
    for failure in 0..7 {
        let mut probe = MoveReadProbe::default();
        match failure {
            0 => probe.ack_forward_cost = MOVE_CONFIRMATION_BUDGET,
            1 => probe.ack_target_cost = MOVE_CONFIRMATION_BUDGET,
            2 => probe.ack_other_cost = MOVE_CONFIRMATION_BUDGET,
            // Desktop call 2 is the scope read after a positive ACK, not its
            // preceding scope read. It still consumes the original total budget.
            3 => { probe.desktop_costs.insert(2, MOVE_CONFIRMATION_BUDGET); }
            4 => probe.missing_forward_for = Duration::from_millis(651),
            5 => probe.missing_reverse = true,
            _ => probe.present_in_other = true,
        }
        let (mut state, guard) = move_probe_fixture(false, probe);
        let window = state.sys.windows[&1].0;
        let original = (state.owned[&window].lease, state.owned[&window].witness);
        let writes = state.sys.moved.len();
        let destroyed = state.sys.destroyed.len();
        let result = state.run(&request(1, SHOW, 3), &guard);
        let probe = state.sys.move_read_probe.as_ref().unwrap();
        assert_eq!((result.status, result.detail), (TIMEOUT, Why::Uncertain as u32), "ACK case {failure}");
        assert_eq!(state.sys.now() - probe.began.get().unwrap(), Duration::from_millis(if failure < 4 { 650 } else { 652 }));
        assert_eq!(probe.see_calls.get(), 0, "an expired total budget never starts a full view");
        assert_pending_return(&state, original, writes, destroyed);
    }
}

#[test]
fn expired_ack_wait_never_starts_another_scope_read() {
    for (read_ms, completed_attempts, elapsed_ms) in [(646, 1, 650), (649, 1, 653), (321, 2, 650)] {
        let (mut state, guard) = move_probe_fixture(false, MoveReadProbe {
            ack_forward_cost: Duration::from_millis(read_ms),
            missing_forward_for: MOVE_CONFIRMATION_BUDGET,
            ..Default::default()
        });
        let window = state.sys.windows[&1].0;
        let original = (state.owned[&window].lease, state.owned[&window].witness);
        let writes = state.sys.moved.len();
        let destroyed = state.sys.destroyed.len();
        let result = state.run(&request(1, SHOW, 3), &guard);
        let probe = state.sys.move_read_probe.as_ref().unwrap();
        assert_eq!((result.status, result.detail), (TIMEOUT, Why::Uncertain as u32));
        assert_eq!(state.sys.now() - probe.began.get().unwrap(), Duration::from_millis(elapsed_ms));
        assert_eq!(probe.desktop_calls.get(), completed_attempts, "only in-budget attempts read the opening scope");
        assert_eq!(probe.see_calls.get(), 0);
        assert_pending_return(&state, original, writes, destroyed);
    }
}

#[test]
fn timed_out_hide_ack_retains_the_original_for_worker_return() {
    for scope_read in [1, 2] {
        // The move took effect. Either the opening scope or the scope closing
        // a positive membership read returns after the original deadline.
        let (mut state, guard) = move_probe_fixture(true, MoveReadProbe {
            desktop_costs: BTreeMap::from([(scope_read, MOVE_CONFIRMATION_BUDGET + Duration::from_millis(1))]),
            ..Default::default()
        });
        let hide = request(1, HIDE, 2);
        let lease = Lease::from(&hide).unwrap();
        let witness = state.sys.bind(lease.window).unwrap();
        let writes = state.sys.moved.len();
        let destroyed = state.sys.destroyed.len();
        let result = state.run(&hide, &guard);
        assert_eq!((result.status, result.detail), (TIMEOUT, Why::Uncertain as u32));
        assert_eq!(state.sys.move_read_probe.as_ref().unwrap().see_calls.get(), 0);
        let parked = state.slots[&lease.slot].id;
        let bound = &state.owned[&lease.window];
        assert_eq!((bound.lease, bound.witness, bound.pending_target.get()), (lease, witness, Some(parked)));
        assert_eq!(state.sys.windows[&1].1, parked);
        assert_eq!(state.sys.moved.len(), writes + 1);
        assert_eq!(state.sys.destroyed.len(), destroyed);

        state.sys.move_read_probe = None;
        assert_eq!(state.run(&launch_request(RELEASE_SPACES), &guard).status, PASS);
        assert_eq!(state.sys.windows[&1].1, lease.slot.home.id);
        assert_eq!(state.sys.moved.len(), writes + 2);
        assert_eq!(&state.sys.destroyed[destroyed..], &[parked]);
        assert!(state.owned.is_empty() && state.slots.is_empty());
    }
}

#[test]
fn slow_positive_move_views_finish_under_the_original_request_authority() {
    for operation in [SHOW, HIDE, RELEASE_SPACES] {
        for (ack_ms, costs, elapsed_ms) in [
            (0, [325, 325, 0, 0], 650),
            (0, [0, 0, 325, 325], 650),
            (100, [140, 140, 140, 140], 660),
            // A launch-canary-like first view takes 1368 ms after a quick ACK.
            (65, [684, 684, 100, 100], 1633),
            (0, [100, 100, 684, 684], 1568),
        ] {
            let (mut state, _) = move_probe_fixture(operation == HIDE, MoveReadProbe {
                ack_forward_cost: Duration::from_millis(ack_ms),
                see_costs: RefCell::new(costs.into_iter().map(Duration::from_millis).collect()),
                // Completing positive evidence never sleeps or resends a move.
                poll_wait_costs: RefCell::new(VecDeque::from([Duration::from_secs(3)])),
                ..Default::default()
            });
            let mut command = if operation == RELEASE_SPACES { launch_request(operation) } else { request(1, operation, 3) };
            command.timeout_ms = 2000;
            let guard = TimedMoveAuthority::new(&state.sys, Duration::from_millis(command.timeout_ms.into()), Rc::new(Cell::new(true)));
            let writes = state.sys.moved.len();
            let result = state.run(&command, &guard);
            let probe = state.sys.move_read_probe.as_ref().unwrap();
            assert_eq!(result.status, PASS, "operation {operation}, ACK {ack_ms} ms, native costs {costs:?}");
            assert_eq!(probe.see_calls.get(), 4, "both complete views reread the original AX object around fresh membership");
            assert!(probe.see_costs.borrow().is_empty());
            assert_eq!(probe.poll_wait_costs.borrow().len(), 1, "positive confirmation does not schedule retries");
            assert_eq!(state.sys.now() - probe.began.get().unwrap(), Duration::from_millis(elapsed_ms));
            assert_eq!(state.sys.moved.len(), writes + 1);
            assert_eq!(state.owned.is_empty(), operation != HIDE);
            assert_eq!(state.slots.is_empty(), operation != HIDE);
            if operation == HIDE {
                assert_eq!(state.owned[&state.sys.windows[&1].0].pending_target.get(), None);
            }
            assert!(!state.failed);
        }
    }
}

#[test]
fn slow_positive_views_after_a_delayed_ack_do_not_restart_the_move() {
    let (mut state, _) = move_probe_fixture(false, MoveReadProbe {
        missing_forward_for: Duration::from_millis(20),
        poll_wait_costs: RefCell::new(VecDeque::from([Duration::from_millis(180)])),
        see_costs: RefCell::new([235, 235, 100, 100].into_iter().map(Duration::from_millis).collect()),
        ..Default::default()
    });
    let guard = TimedMoveAuthority::new(&state.sys, Duration::from_secs(2), Rc::new(Cell::new(true)));
    let writes = state.sys.moved.len();
    assert_eq!(state.run(&request(1, SHOW, 3), &guard).status, PASS);
    let probe = state.sys.move_read_probe.as_ref().unwrap();
    assert_eq!(probe.see_calls.get(), 4);
    assert_eq!(state.sys.now() - probe.began.get().unwrap(), Duration::from_millis(850));
    assert_eq!(state.sys.moved.len(), writes + 1);
    assert!(state.owned.is_empty() && state.slots.is_empty() && !state.failed);
}

#[test]
fn slow_scope_reads_between_positive_views_keep_the_original_request_authority() {
    // Post-move Desktop reads: ACK before/after (1/2), view 1 before/inside/after
    // (3/4/5), view 2 before/inside/after (6/7/8). Costs occur inside native reads.
    for operation in [SHOW, HIDE, RELEASE_SPACES] {
        for delayed_scope in [5, 6, 8] {
            let (mut state, _) = move_probe_fixture(operation == HIDE, MoveReadProbe {
                desktop_costs: BTreeMap::from([(delayed_scope, MOVE_CONFIRMATION_BUDGET)]),
                ..Default::default()
            });
            let guard = TimedMoveAuthority::new(&state.sys, Duration::from_secs(2), Rc::new(Cell::new(true)));
            let command = if operation == RELEASE_SPACES { launch_request(operation) } else { request(1, operation, 3) };
            let writes = state.sys.moved.len();
            assert_eq!(state.run(&command, &guard).status, PASS, "operation {operation}, scope read {delayed_scope}");
            let probe = state.sys.move_read_probe.as_ref().unwrap();
            assert_eq!(probe.see_calls.get(), 4);
            assert_eq!(state.sys.now() - probe.began.get().unwrap(), MOVE_CONFIRMATION_BUDGET);
            assert_eq!(state.sys.moved.len(), writes + 1);
            assert_eq!(state.owned.is_empty(), operation != HIDE);
            assert!(!state.failed);
        }
    }
}

#[test]
fn a_first_full_view_cannot_start_after_the_move_observation_budget() {
    for operation in [SHOW, HIDE, RELEASE_SPACES] {
        let (mut state, _) = move_probe_fixture(operation == HIDE, MoveReadProbe {
            desktop_costs: BTreeMap::from([(3, MOVE_CONFIRMATION_BUDGET)]),
            ..Default::default()
        });
        let guard = TimedMoveAuthority::new(&state.sys, Duration::from_secs(2), Rc::new(Cell::new(true)));
        let lease = Lease::from(&request(1, HIDE, 3)).unwrap();
        let original = (lease, state.sys.bind(lease.window).unwrap());
        let command = if operation == RELEASE_SPACES { launch_request(operation) } else { request(1, operation, 3) };
        let writes = state.sys.moved.len();
        let destroyed = state.sys.destroyed.len();
        let result = state.run(&command, &guard);
        assert_eq!((result.status, result.detail), (TIMEOUT, Why::Uncertain as u32));
        assert_eq!(state.sys.move_read_probe.as_ref().unwrap().see_calls.get(), 0);
        let target = if operation == HIDE { state.slots[&lease.slot].id } else { lease.slot.home.id };
        assert_pending_move(&state, original, target, writes, destroyed);
    }
}

#[test]
fn original_request_expiration_before_during_or_after_either_view_retains_the_move() {
    for operation in [SHOW, HIDE, RELEASE_SPACES] {
        for (stage, deadline_ms, costs, scope_cost, reads) in [
            ("before first view", 400, [0, 0, 0, 0], Some((3, 400)), 0),
            ("during first view", 1000, [600, 600, 0, 0], None, 2),
            ("after first view", 1000, [300, 300, 0, 0], Some((5, 400)), 2),
            ("before second view", 1000, [350, 350, 0, 0], Some((6, 300)), 2),
            ("during second view", 1000, [350, 350, 150, 150], None, 4),
            ("after second view", 1000, [350, 350, 100, 100], Some((8, 100)), 4),
        ] {
            let (mut state, _) = move_probe_fixture(operation == HIDE, MoveReadProbe {
                see_costs: RefCell::new(costs.into_iter().map(Duration::from_millis).collect()),
                desktop_costs: scope_cost.into_iter().map(|(call, cost)| (call, Duration::from_millis(cost))).collect(),
                ..Default::default()
            });
            let lease = Lease::from(&request(1, HIDE, 3)).unwrap();
            let original = (lease, state.sys.bind(lease.window).unwrap());
            let mut command = if operation == RELEASE_SPACES { launch_request(operation) } else { request(1, operation, 3) };
            command.timeout_ms = deadline_ms;
            let guard = TimedMoveAuthority::new(&state.sys, Duration::from_millis(deadline_ms.into()), Rc::new(Cell::new(true)));
            let writes = state.sys.moved.len();
            let destroyed = state.sys.destroyed.len();
            let result = state.run(&command, &guard);
            assert_eq!((result.status, result.detail), (TIMEOUT, Why::Stale as u32), "operation {operation}, {stage}");
            assert_eq!(state.sys.move_read_probe.as_ref().unwrap().see_calls.get(), reads, "operation {operation}, {stage}");
            assert_eq!([result.frame.x, result.frame.y, result.frame.width, result.frame.height], [0.0; 4]);
            let target = if operation == HIDE { state.slots[&lease.slot].id } else { lease.slot.home.id };
            assert_pending_move(&state, original, target, writes, destroyed);
        }
    }
}

#[test]
fn positive_views_cannot_outlive_authority_revocation_or_scope_changes() {
    for operation in [SHOW, HIDE, RELEASE_SPACES] {
        for failure in 0..7 {
            // False represents either cancellation or an epoch superseded by
            // newer input, both of which invalidate the original Control.
            let allowed = Rc::new(Cell::new(true));
            let mut probe = MoveReadProbe {
                see_costs: RefCell::new(VecDeque::from([Duration::from_millis(350); 2])),
                ..Default::default()
            };
            let expected = match failure {
                0 => { probe.revoke_on_desktop = Some((2, allowed.clone())); (CANCELLED, Why::Stale) }
                1 => { probe.revoke_on_see = Some((2, allowed.clone())); (CANCELLED, Why::Stale) }
                2 => { probe.revoke_on_see = Some((4, allowed.clone())); (CANCELLED, Why::Stale) }
                3 => { probe.revoke_on_desktop = Some((6, allowed.clone())); (CANCELLED, Why::Stale) }
                4 => { probe.revoke_on_desktop = Some((8, allowed.clone())); (CANCELLED, Why::Stale) }
                5 => { probe.changed_scope_on_desktop = Some(5); (UNKNOWN, Why::Scope) }
                _ => { probe.changed_scope_on_desktop = Some(8); (UNKNOWN, Why::Scope) }
            };
            let (mut state, _) = move_probe_fixture(operation == HIDE, probe);
            let guard = TimedMoveAuthority::new(&state.sys, Duration::from_secs(2), allowed);
            let lease = Lease::from(&request(1, HIDE, 3)).unwrap();
            let original = (lease, state.sys.bind(lease.window).unwrap());
            let command = if operation == RELEASE_SPACES { launch_request(operation) } else { request(1, operation, 3) };
            let writes = state.sys.moved.len();
            let destroyed = state.sys.destroyed.len();
            let result = state.run(&command, &guard);
            assert_eq!((result.status, result.detail), (expected.0, expected.1 as u32), "operation {operation}, post-read case {failure}");
            let target = if operation == HIDE { state.slots[&lease.slot].id } else { lease.slot.home.id };
            assert_pending_move(&state, original, target, writes, destroyed);
        }
    }
}

#[test]
fn positive_identity_or_geometry_conflicts_never_use_confirmation_grace() {
    for geometry in [false, true] {
        let (mut state, guard) = move_probe_fixture(false, MoveReadProbe {
            see_costs: RefCell::new(VecDeque::from([Duration::from_millis(350); 2])),
            fault_on_see: (!geometry).then_some((3, Why::Identity)),
            changed_frame_on_see: geometry.then_some(3),
            ..Default::default()
        });
        let window = state.sys.windows[&1].0;
        let original = (state.owned[&window].lease, state.owned[&window].witness);
        let writes = state.sys.moved.len();
        let destroyed = state.sys.destroyed.len();
        let result = state.run(&request(1, SHOW, 3), &guard);
        assert_eq!((result.status, result.detail), (UNKNOWN, Why::Identity as u32));
        assert_eq!(state.sys.move_read_probe.as_ref().unwrap().see_calls.get(), if geometry { 4 } else { 3 });
        assert_pending_return(&state, original, writes, destroyed);
    }
}

#[test]
fn delayed_hidden_ax_reply_rechecks_only_the_issued_move_and_requires_two_full_views() {
    // 20331439 / 51099731302 attempt 2: membership confirmed at 1.598 ms,
    // AXWindows returned -25204 at 367 ms on the original hidden document.
    for scenario in ["recovered", "identity", "membership", "late", "expired", "cancel", "geometry",
                     "second-late", "repeated", "delayed-ack", "changed-scope"] {
        let allowed = Rc::new(Cell::new(true));
        let mut probe = MoveReadProbe {
            ack_forward_cost: Duration::from_millis(2),
            see_costs: RefCell::new([365, 2, 2, 2, 2].into_iter().map(Duration::from_millis).collect()),
            fault_on_see: Some((1, Why::AXCannotComplete)),
            ..Default::default()
        };
        match scenario {
            "identity" => probe.fault_on_see = Some((1, Why::Identity)),
            "membership" => probe.fault_on_see = Some((1, Why::Membership)),
            "late" => probe.see_costs.get_mut()[0] = MOVE_CONFIRMATION_BUDGET,
            "expired" => probe.poll_wait_costs.get_mut().push_back(MOVE_CONFIRMATION_BUDGET),
            "cancel" => probe.revoke_on_see = Some((1, allowed.clone())),
            "repeated" => probe.second_ax_miss_on_see = Some(2),
            "delayed-ack" => probe.ack_forward_cost = Duration::from_millis(160),
            "changed-scope" => probe.changed_scope_on_desktop = Some(4),
            "geometry" => probe.changed_frame_on_see = Some(4),
            "second-late" => probe.see_costs.get_mut()[4] = Duration::from_millis(300),
            _ => {}
        }
        let (mut state, _) = move_probe_fixture(true, probe);
        let writes = state.sys.moved.len();
        let destroyed = state.sys.destroyed.len();
        let result = state.run(&request(1, HIDE, 3), &MoveAuthority(allowed));
        let probe = state.sys.move_read_probe.as_ref().unwrap();
        assert_eq!(state.sys.moved.len(), writes + 1, "{scenario}");
        assert_eq!(state.sys.destroyed.len(), destroyed, "{scenario}");
        let original = &state.owned[&state.sys.windows[&1].0];
        if scenario == "recovered" {
            assert_eq!(result.status, PASS);
            assert_eq!(probe.see_calls.get(), 5);
            assert_eq!(original.pending_target.get(), None);
            assert!(!state.failed);
        } else {
            assert_ne!(result.status, PASS, "{scenario}");
            match scenario {
                "repeated" => assert_eq!(probe.see_calls.get(), 2),
                "geometry" | "second-late" => assert_eq!(probe.see_calls.get(), 5),
                _ => assert_eq!(probe.see_calls.get(), 1, "{scenario}"),
            }
            assert_eq!(original.pending_target.get(), Some(probe.target.get()));
        }
    }
}

#[test]
fn transient_full_view_errors_cannot_borrow_the_positive_confirmation_budget() {
    for fault in [Why::Membership, Why::Readback, Why::AXCannotComplete] {
        for scenario in 0..4 {
            let (costs, fault_at, reads, elapsed_ms) = match scenario {
                0 => (vec![0, 60, 60], 1, 3, 124),
                1 => (vec![80, 80], 3, 3, 160),
                2 => (vec![116], 1, 1, 120),
                _ => (vec![350, 350], 3, 3, 700),
            };
            let (mut state, guard) = move_probe_fixture(false, MoveReadProbe {
                see_costs: RefCell::new(costs.into_iter().map(Duration::from_millis).collect()),
                fault_on_see: Some((fault_at, fault)),
                ..Default::default()
            });
            let window = state.sys.windows[&1].0;
            let original = (state.owned[&window].lease, state.owned[&window].witness);
            let writes = state.sys.moved.len();
            let destroyed = state.sys.destroyed.len();
            let result = state.run(&request(1, SHOW, 3), &guard);
            let probe = state.sys.move_read_probe.as_ref().unwrap();
            assert_eq!((result.status, result.detail), (TIMEOUT, Why::Uncertain as u32));
            assert_eq!(probe.see_calls.get(), reads, "no new read follows an expired transient-error deadline, even after the poll wait");
            assert_eq!(state.sys.now() - probe.began.get().unwrap(), Duration::from_millis(elapsed_ms));
            assert_pending_return(&state, original, writes, destroyed);
        }
    }
}

#[test]
fn recovered_full_view_must_return_before_the_original_retry_deadline() {
    let (mut state, guard) = move_probe_fixture(false, MoveReadProbe {
        see_costs: RefCell::new([0, 50, 50, 80, 80].into_iter().map(Duration::from_millis).collect()),
        fault_on_see: Some((1, Why::AXCannotComplete)),
        ..Default::default()
    });
    let writes = state.sys.moved.len();
    assert_eq!(state.run(&request(1, SHOW, 3), &guard).status, PASS);
    let probe = state.sys.move_read_probe.as_ref().unwrap();
    assert_eq!(probe.see_calls.get(), 5, "the recovered view and its consecutive successor are both complete");
    assert_eq!(state.sys.now() - probe.began.get().unwrap(), Duration::from_millis(264));
    assert_eq!(state.sys.moved.len(), writes + 1);
    assert!(state.owned.is_empty() && state.slots.is_empty() && !state.failed);
}

fn launch_request(op: u32) -> Request {
    Request {
        backend: SPACES,
        operation: op,
        intent: [17; 16],
        epoch: 1,
        timeout_ms: 2000,
        ..Request::default()
    }
}

#[test]
fn same_app_siblings_and_a_foreign_app_share_a_hidden_group_without_moving_the_bystander() {
    let (mut s, a) = setup();
    assert_eq!(s.run(&request(1, TRIAL, 1), &a).status, PASS);
    let mut foreign = request(3, HIDE, 4);
    foreign.pid += 1;
    s.sys.windows.get_mut(&3).unwrap().0.pid = foreign.pid;
    assert_eq!(s.run(&request(1, HIDE, 2), &a).status, PASS);
    assert_eq!(s.run(&foreign, &a).status, PASS);
    let hidden = s.sys.windows[&1].1;
    assert_eq!(s.sys.windows[&3].1, hidden, "cross-app members share the group's hidden Space");
    assert_eq!(s.sys.windows[&2].1, 10, "same-app sibling is independently visible");
    let result = s.run(&launch_request(RELEASE_SPACES), &a);
    assert_eq!((result.status, result.owned), (PASS, 0));
    assert!(s.owned.is_empty() && s.slots.is_empty());
    assert!(s.sys.windows.values().all(|w| w.1 == 10));
    assert!(s.sys.moved.iter().all(|(route, _, _, _)| *route == Route::Bridge));
}

#[test]
fn overview_release_uses_two_real_views_and_the_original_logical_ax_layout() {
    for presentation in ["onscreen", "offscreen", "animating"] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        state.sys.overview_cg_frame = Some([18., 79., 48., 42.]);
        state.sys.overview_visible = Some(presentation != "offscreen");
        state.sys.move_read_probe = Some(MoveReadProbe::default());
        if presentation == "animating" {
            state.sys.move_read_probe.as_mut().unwrap().changed_frame_on_see = Some(2);
        }
        let writes = state.sys.moved.len();
        let mut release = launch_request(RELEASE_SPACES);
        release.flags = SPACES_OVERVIEW_RETURN;
        assert!(release.valid());
        let result = state.run(&release, &guard);
        assert_eq!((result.status, result.owned), (PASS, 0), "{presentation}");
        assert!(state.owned.is_empty() && state.slots.is_empty());
        assert_eq!(state.sys.windows[&1].1, 10);
        assert_eq!(state.sys.moved.len(), writes + 1, "only the original return is written");
        assert!(state.sys.move_read_probe.as_ref().unwrap().see_calls.get() >= 4,
            "each of the two full views reads the real original twice");
        assert!(state.sys.overview_ax_reads.get() >= 4,
            "pre-move and both post-move logical frames are actually read");
    }
}

#[test]
fn overview_release_reconciles_an_already_returned_invisible_original_without_another_move() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
    let original = state.sys.windows[&1].0;
    state.sys.windows.get_mut(&1).unwrap().1 = 10;
    state.owned[&original].pending_target.set(Some(10));
    state.sys.overview_cg_frame = Some([18., 79., 48., 42.]);
    state.sys.overview_visible = Some(false);
    let writes = state.sys.moved.len();
    let mut release = launch_request(RELEASE_SPACES);
    release.flags = SPACES_OVERVIEW_RETURN;
    let result = state.run(&release, &guard);
    assert_eq!((result.status, result.owned), (PASS, 0));
    assert!(state.owned.is_empty() && state.slots.is_empty());
    assert_eq!(state.sys.windows[&1].1, 10);
    assert_eq!(state.sys.moved.len(), writes, "the confirmed original return is never replayed");
    assert!(state.sys.overview_ax_reads.get() >= 3,
        "both reconciliation views check the retained original logical frame");
}

#[test]
fn ordinary_show_and_release_do_not_accept_overview_geometry() {
    for operation in [SHOW, RELEASE_SPACES] {
        for presentation in ["geometry", "offscreen"] {
            let (mut state, guard) = setup();
            assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
            assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
            let original = state.sys.windows[&1].0;
            if presentation == "geometry" { state.sys.overview_cg_frame = Some([18., 79., 48., 42.]); }
            else { state.sys.overview_visible = Some(false); }
            let writes = state.sys.moved.len();
            let input = if operation == SHOW { request(1, SHOW, 3) } else { launch_request(operation) };
            let result = state.run(&input, &guard);
            let expected = if presentation == "geometry" { (UNKNOWN, Why::Identity as u32) }
                else { (TIMEOUT, Why::Uncertain as u32) };
            assert_eq!((result.status, result.detail), expected, "{presentation}");
            assert_eq!(state.sys.overview_ax_reads.get(), 0, "ordinary paths do not add the overview probe");
            assert_eq!(state.sys.moved.len(), writes + 1);
            assert_eq!(state.owned[&original].pending_target.get(), Some(10));
        }
    }
}

#[test]
fn overview_release_keeps_real_identity_layout_and_membership_failures_unresolved() {
    for fault in ["logical-before", "logical-after", "logical-second-post", "ax-unavailable", "receiver", "membership"] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        assert_eq!(state.run(&request(1, HIDE, 2), &guard).status, PASS);
        let original = state.sys.windows[&1].0;
        state.sys.overview_cg_frame = Some([18., 79., 48., 42.]);
        state.sys.overview_visible = Some(false);
        state.sys.move_read_probe = Some(MoveReadProbe::default());
        match fault {
            "logical-before" => state.sys.restored_ax_frame = Some([1., 0., 100., 100.]),
            "logical-after" => state.sys.overview_ax_after_move = Some(Ok([1., 0., 100., 100.])),
            "logical-second-post" => {
                state.sys.overview_ax_after_move = Some(Ok([1., 0., 100., 100.]));
                state.sys.overview_ax_change_at = 4;
            }
            "ax-unavailable" => state.sys.overview_ax_after_move = Some(Err(unknown(Why::AXCannotComplete))),
            "receiver" => state.sys.windows.get_mut(&1).unwrap().2 += 1,
            "membership" => state.sys.move_read_probe.as_mut().unwrap().missing_reverse = true,
            _ => unreachable!(),
        }
        let writes = state.sys.moved.len();
        let mut release = launch_request(RELEASE_SPACES);
        release.flags = SPACES_OVERVIEW_RETURN;
        let result = state.run(&release, &guard);
        assert_ne!(result.status, PASS, "{fault}");
        assert!(state.owned.contains_key(&original) && !state.slots.is_empty(), "{fault}");
        let issued = matches!(fault, "logical-after" | "logical-second-post" | "ax-unavailable" | "membership");
        assert_eq!(state.sys.moved.len(), writes + usize::from(issued), "{fault}");
        assert_eq!(state.owned[&original].pending_target.get(), issued.then_some(10), "{fault}");
    }
}

#[test]
fn overview_context_is_valid_only_on_the_spaces_release_operation() {
    for backend in [CORNER, SPACES] {
        for operation in PROBE..=HIDE_MINIMIZED {
            let mut input = launch_request(operation);
            input.backend = backend;
            input.flags = SPACES_OVERVIEW_RETURN;
            assert_eq!(input.valid(), backend == SPACES && operation == RELEASE_SPACES);
        }
    }
}

#[test]
fn switching_native_desktops_does_not_fail_hidden_groups_or_move_any_window() {
    let (mut s, a) = setup();
    assert_eq!(s.run(&request(1, TRIAL, 1), &a).status, PASS);
    assert_eq!(s.run(&request(1, HIDE, 2), &a).status, PASS);
    s.sys.spaces.insert(11);
    s.sys.managed_roster = vec![
        Desktop { display: [5; 16], uuid: [6; 16], id: 10, kind: 0, current: 0 },
        Desktop { display: [5; 16], uuid: [7; 16], id: 11, kind: 0, current: 1 },
    ];
    let writes = s.sys.moved.len();
    s.observe_health();
    assert!(!s.failed);
    assert_eq!(s.run(&request(1, HEALTH, 3), &a).status, PASS);
    assert_eq!(s.sys.moved.len(), writes);
    let result = s.run(&launch_request(RELEASE_SPACES), &a);
    assert_eq!((result.status, result.owned), (PASS, 0));
    assert_eq!(s.sys.windows[&1].1, 10, "quit restores to the window's own Desktop");
    assert_eq!(s.sys.managed_roster[1].current, 1, "no desktop switch was requested");
}

#[test]
fn closed_and_reused_window_ids_are_forgotten_without_moving_the_new_lifetime() {
    for reused in [false, true] {
        let (mut s, a) = setup();
        assert_eq!(s.run(&request(1, TRIAL, 1), &a).status, PASS);
        assert_eq!(s.run(&request(1, HIDE, 2), &a).status, PASS);
        if reused {
            let row = s.sys.windows.get_mut(&1).unwrap();
            row.0.birth += 1;
            row.1 = 10;
        } else { s.sys.windows.remove(&1); }
        let writes = s.sys.moved.len();
        let result = s.run(&launch_request(RELEASE_SPACES), &a);
        assert_eq!((result.status, result.owned), (PASS, 0));
        assert_eq!(s.sys.moved.len(), writes, "no move is sent to a departed lifetime");
        assert_eq!(s.sys.spaces, Rows::from([10]));
    }
}

#[test]
fn release_cleans_an_empty_failed_candidate_without_claiming_foreign_window_success() {
    let (mut s, mut a) = setup();
    a.approved = Some(Route::Bridge);
    assert_eq!(s.run(&launch_request(RELEASE_SPACES), &a).status, PASS);
    assert!(s.sys.moved.is_empty() && s.route.is_none());
    assert_eq!(s.run(&request(1, PROBE, 1), &a).status, UNKNOWN);
}

#[test]
fn visible_readback_after_an_ax_transport_miss_requires_the_same_receiver_and_two_fresh_views() {
    for case in ["recover", "repeat", "deadline", "cancel", "changed", "foreign", "initial", "new-lease", "wrong-space"] {
        let (mut state, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        assert_eq!(state.run(&launch_request(LAUNCH), &guard).status, PASS);
        let window = state.sys.windows[&1].0;
        let writes = state.sys.moved.len();
        if case != "initial" {
            assert_eq!(state.run(&request(1, READBACK, 2), &guard).status, PASS);
        }
        let mut query = request(1, READBACK, 3);
        if case == "new-lease" { query.lifetime = [7;16]; }
        if case == "wrong-space" { state.sys.windows.get_mut(&1).unwrap().1 = 777; }
        state.sys.return_binding_observations.set(0);
        state.sys.pending_cannot_complete_return_reads.set(if case == "repeat" { 2 } else { 1 });
        state.sys.return_binding_read_cost = if case == "deadline" {
            AX_OBSERVATION_BUDGET
        } else { Duration::from_millis(310) };
        if case == "changed" { state.sys.windows.get_mut(&1).unwrap().2 += 1; }
        if case == "foreign" { state.sys.binding_faults.borrow_mut().push_back(Why::Membership); }
        let result = if case == "cancel" {
            let auth = TimedMoveAuthority::new(&state.sys, Duration::from_millis(230), Rc::new(Cell::new(true)));
            let lease = Lease::from(&query).unwrap();
            let c = state.connect().unwrap();
            assert!(matches!(state.read(c, lease, &auth), Err(Fault(TIMEOUT, Why::Stale))));
            None
        } else { Some(state.run(&query, &guard)) };
        if let Some(receipt) = result {
            assert_eq!(receipt.status == PASS, case == "recover", "{case}");
            if case == "recover" { assert_eq!(receipt.flags & (VISIBLE | OWNED), VISIBLE); }
        }
        let expected = match case { "recover" => 3, "repeat" | "wrong-space" => 2, _ => 1 };
        assert_eq!(state.sys.return_binding_observations.get(), expected, "{case}");
        assert_eq!(state.sys.moved.len(), writes, "{case}");
        assert!(state.slots.is_empty() && state.owned.is_empty());
        assert_eq!(state.visible.contains_key(&window), case != "initial");
    }
}

#[test]
fn visible_readback_enrolls_the_never_hidden_current_window_without_claiming_ownership() {
    let (mut state, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    assert_eq!(state.run(&launch_request(LAUNCH), &guard).status, PASS);
    assert!(state.visible.is_empty());
    let writes = state.sys.moved.len();
    let registered = state.run(&request(1, READBACK, 2), &guard);
    assert_eq!((registered.status, registered.owned, registered.flags & OWNED), (PASS, 0, 0));
    assert_eq!(state.sys.moved.len(), writes);
    let window = state.sys.windows[&1].0;
    assert_eq!(state.visible[&window].witness, state.sys.windows[&1].2);
    state.sys.windows.get_mut(&1).unwrap().3 = true;
    let retired = state.run(&request(1, HIDE_MINIMIZED, 3), &guard);
    assert_eq!(retired.status, PASS);
    assert_eq!(state.sys.minimize_writes, vec![(1, retired.native_id, false)]);
    assert_eq!(state.run(&request(1, SHOW, 4), &guard).status, PASS);
    assert!(state.visible.contains_key(&window), "SHOW preserves the same original binding for a later native mini event");
    let before_release = state.sys.moved.len();
    let released = state.run(&launch_request(RELEASE_SPACES), &guard);
    assert_eq!((released.status, released.owned), (PASS, 0));
    assert!(state.visible.is_empty());
    assert_eq!(state.sys.moved.len(), before_release, "dropping read-only bindings never sends a window move");
}

#[test]
fn mini_adoption_requires_the_registered_original_lifetime_and_never_rebinds_a_replacement() {
    for change in 0..4 {
        let (mut state, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        assert_eq!(state.run(&launch_request(LAUNCH), &guard).status, PASS);
        if change != 0 { assert_eq!(state.run(&request(1, READBACK, 2), &guard).status, PASS); }
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        let mut mini = request(1, HIDE_MINIMIZED, 3);
        match change {
            1 => mini.lifetime[0] += 1,
            2 => mini.generation[0] += 1,
            3 => state.sys.windows.get_mut(&1).unwrap().2 += 1,
            _ => (), // A pre-existing, never-registered Dock item.
        }
        let writes = state.sys.moved.len();
        let result = state.run(&mini, &guard);
        assert_ne!(result.status, PASS);
        assert_eq!(result.owned, 0);
        assert_eq!(state.sys.moved.len(), writes);
        assert!(state.sys.minimize_writes.is_empty());
    }
}

#[test]
fn yellow_keeps_native_minimization_if_the_alternate_input_receiver_is_lost() {
    for loss in 1..=3 {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        state.sys.lost_mini_focus_at = Some(loss);
        let moves = state.sys.moved.len();
        let spaces = state.sys.spaces.clone();
        let result = state.run(&request(1, HIDE_MINIMIZED, 2), &guard);
        assert_ne!(result.status, PASS);
        assert!(state.sys.minimize_writes.is_empty());
        if loss == 1 {
            assert!(state.owned.is_empty());
            assert_eq!(state.sys.spaces, spaces);
        }
        assert_eq!(state.sys.moved.len() - moves, usize::from(loss == 3));
        assert_eq!(state.run(&launch_request(RELEASE_SPACES), &guard).status, PASS);
        assert!(state.sys.windows[&1].3);
        assert_eq!(state.sys.windows[&1].1, 10);
        assert!(state.sys.minimize_writes.is_empty());
    }
}

#[test]
fn yellow_requires_the_same_input_receiver_in_both_completed_observations() {
    for loss in [4, 5] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        state.sys.lost_mini_focus_at = Some(loss);
        let result = state.run(&request(1, HIDE_MINIMIZED, 2), &guard);
        assert_eq!((result.status, result.detail), (UNKNOWN, Why::MinimizedFocus as u32));
        assert_eq!(state.sys.minimize_writes.len(), 1);
        assert_eq!(state.run(&launch_request(RELEASE_SPACES), &guard).status, PASS);
        assert_eq!(state.sys.windows[&1].1, 10);
        assert!(state.owned.is_empty() && state.slots.is_empty());
    }
}

#[test]
fn yellow_shown_receiver_recovers_the_original_document_only_after_visible_readback() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    let original = state.sys.windows[&1].0;
    let document = state.visible[&original].witness;
    state.sys.windows.get_mut(&1).unwrap().3 = true;
    assert_eq!(state.run(&request(1, HIDE_MINIMIZED, 2), &guard).status, PASS);
    let adopted = state.owned[&original].witness;
    assert_ne!(adopted, document);
    let shown = state.run(&request(1, SHOW, 3), &guard);
    assert_eq!(shown.status, PASS);
    assert_eq!([shown.frame.x, shown.frame.y, shown.frame.width, shown.frame.height], [0.0; 4],
        "a yellow-button witness must still re-enroll through its strict document READBACK");
    assert_eq!(state.visible[&original].witness, adopted);
    assert_eq!(state.run(&request(1, READBACK, 4), &guard).status, PASS);
    assert_eq!(state.visible[&original].witness, document);
    assert_eq!(state.sys.windows[&1].1, 10);
}

#[test]
fn yellow_ordinary_show_and_readback_reprove_a_sibling_for_the_next_original_ticket() {
    use SiblingFocus::{Receiver, MinimizedOriginal};
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    assert_eq!(state.run(&request(3, READBACK, 2), &guard).status, PASS);
    state.sys.mini_focus_receiver = Some(1);
    state.sys.windows.get_mut(&3).unwrap().3 = true;
    assert_eq!(state.run(&request(3, HIDE_MINIMIZED, 3), &guard).status, PASS);
    assert_eq!(state.run(&request(3, SHOW, 4), &guard).status, PASS);
    assert_eq!(state.run(&request(3, READBACK, 5), &guard).status, PASS);
    state.sys.mini_focus_receiver = Some(3);
    state.sys.windows.get_mut(&1).unwrap().3 = true;
    state.sys.sibling_reads = RefCell::new([Receiver, Receiver, MinimizedOriginal, Receiver, Receiver]
        .into_iter().map(Some).collect());
    let mut original = request(1, HIDE_MINIMIZED, 6);
    let mut receiver = request(3, READBACK, 6);
    original.epoch = 1; original.timeout_ms = 3_000;
    receiver.epoch = original.epoch; receiver.timeout_ms = original.timeout_ms;
    let returned = state.run_with_sibling(&original, &guard, Some(&MinimizedSibling { request: receiver, hid: [7; 5] }));
    assert_eq!(returned.status, PASS);
    assert_eq!(state.sys.sibling_attempts.get(), 1);
    assert_eq!(state.sys.minimize_writes.len(), 2);
    assert_eq!(state.run(&launch_request(RELEASE_SPACES), &guard).status, PASS);
}

#[test]
fn yellow_release_only_restore_does_not_reenroll_a_visible_document() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    let original = state.sys.windows[&1].0;
    state.sys.windows.get_mut(&1).unwrap().3 = true;
    assert_eq!(state.run(&request(1, HIDE_MINIMIZED, 2), &guard).status, PASS);
    let adopted = state.owned[&original].witness;
    assert_eq!(state.run(&request(1, RESTORE, 3), &guard).status, PASS);
    assert!(state.visible[&original].shown.is_none());
    assert_eq!(state.run(&request(1, READBACK, 4), &guard).status, PASS);
    assert_eq!(state.visible[&original].witness, adopted);
}

#[test]
fn yellow_failed_reproof_preserves_the_adopted_reference_and_never_writes() {
    for fault in ["nativeIdentity", "process", "frame", "minimized", "membership", "reusedParking", "hiddenReverse", "role", "axTimeout", "axFrame"] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        let original = state.sys.windows[&1].0;
        if fault == "hiddenReverse" {
            // An enrolled companion keeps the same parking Space live across SHOW.
            assert_eq!(state.run(&request(2, HIDE, 5), &guard).status, PASS);
        }
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        assert_eq!(state.run(&request(1, HIDE_MINIMIZED, 2), &guard).status, PASS);
        assert_eq!(state.run(&request(1, SHOW, 3), &guard).status, PASS);
        let adopted = state.visible[&original].witness;
        let writes = state.sys.moved.len();
        let shown = state.visible.get_mut(&original).unwrap().shown.as_mut().unwrap();
        match fault {
            "nativeIdentity" => state.sys.windows.get_mut(&1).unwrap().2 += 1,
            "process" => state.sys.windows.get_mut(&1).unwrap().0.birth += 1,
            "frame" => shown.original_frame[0] += 1.,
            "minimized" => state.sys.windows.get_mut(&1).unwrap().3 = true,
            "membership" => state.sys.windows.get_mut(&1).unwrap().1 = 99,
            "reusedParking" => { state.sys.spaces.insert(shown.original_parking); }
            "hiddenReverse" => state.sys.extra_reverse_entry = Some((shown.original_parking, 1)),
            "axFrame" => state.sys.restored_ax_frame = Some([1., 0., 100., 100.]),
            "role" => state.sys.document_read_error = Some(Why::Identity),
            "axTimeout" => state.sys.document_read_error = Some(Why::AXCannotComplete),
            _ => unreachable!(),
        }
        assert_ne!(state.run(&request(1, READBACK, 4), &guard).status, PASS, "{fault}");
        if fault == "process" {
            assert!(!state.visible.contains_key(&original), "positively replaced owners are reaped");
        } else {
            assert_eq!(state.visible[&original].witness, adopted, "{fault}");
        }
        assert_eq!(state.sys.moved.len(), writes);
        assert_eq!(state.sys.sibling_attempts.get(), 0);
    }
}

#[test]
fn yellow_returns_an_exact_original_sibling_once_and_demands_two_post_action_proofs() {
    use SiblingFocus::{Receiver, MinimizedOriginal as Hidden};
    for (reads, delivery, cost, passes, attempts) in [
        (vec![Some(Receiver),Some(Receiver),Some(Hidden),Some(Receiver),Some(Receiver)], Delivery::Accepted, Duration::ZERO, true, 1),
        (vec![Some(Receiver);4], Delivery::Accepted, Duration::ZERO, true, 0),
        (vec![Some(Receiver),Some(Receiver),None], Delivery::Accepted, Duration::ZERO, false, 0),
        (vec![Some(Receiver),Some(Receiver),Some(Receiver),Some(Hidden)], Delivery::Accepted, Duration::ZERO, false, 0),
        (vec![Some(Receiver),Some(Receiver),Some(Hidden),Some(Hidden)], Delivery::Accepted, Duration::ZERO, false, 1),
        (vec![Some(Receiver),Some(Receiver),Some(Hidden),Some(Receiver),None], Delivery::Accepted, Duration::ZERO, false, 1),
        (vec![Some(Receiver),Some(Receiver),Some(Hidden)], Delivery::Uncertain, Duration::ZERO, false, 1),
        (vec![Some(Receiver),Some(Receiver),Some(Hidden)], Delivery::Accepted, MINIMIZE_COMPLETION_BUDGET, false, 0),
    ] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        let mut hide = request(1, HIDE_MINIMIZED, 3);
        let mut sibling = request(3, READBACK, 3);
        hide.epoch = 1; hide.timeout_ms = 3000;
        sibling.epoch = hide.epoch; sibling.timeout_ms = hide.timeout_ms;
        assert_eq!(state.run(&sibling, &guard).status, PASS);
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        state.sys.sibling_reads = RefCell::new(reads.into());
        state.sys.sibling_delivery = Some(delivery);
        state.sys.sibling_action_cost = cost;
        let result = state.run_with_sibling(&hide, &guard, Some(&MinimizedSibling { request: sibling, hid: [7;5] }));
        assert_eq!(result.status == PASS, passes);
        assert_eq!(state.sys.sibling_attempts.get(), attempts);
        assert!(state.sys.sibling_reads.borrow().is_empty());
        assert_eq!(state.sys.minimize_writes.len(), 1);
        assert_eq!(state.sys.windows[&3].1, 10);
        assert_eq!(state.run(&launch_request(RELEASE_SPACES), &guard).status, PASS);
        assert_eq!(state.sys.windows[&1].1, 10);
    }
}

#[test]
fn late_yellow_animation_still_needs_both_proofs_after_its_single_sibling_return() {
    use SiblingFocus::{Receiver, MinimizedOriginal as Hidden};
    for final_focus in [Some(Receiver), None] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        let mut hide = request(1, HIDE_MINIMIZED, 3);
        let mut sibling = request(3, READBACK, 3);
        hide.epoch = 1; hide.timeout_ms = 3000;
        sibling.epoch = hide.epoch; sibling.timeout_ms = hide.timeout_ms;
        assert_eq!(state.run(&sibling, &guard).status, PASS);
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        state.sys.unminimize_observation_delay = Duration::from_millis(950);
        state.sys.unminimize_observation_unavailable = true;
        state.sys.unminimize_extra_space = Some((200, Duration::from_millis(950)));
        state.sys.unminimize_read_cost = Duration::from_millis(20);
        state.sys.sibling_action_cost = Duration::from_millis(12);
        state.sys.sibling_reads = RefCell::new(VecDeque::from([
            Some(Receiver), Some(Receiver), Some(Hidden), Some(Receiver), final_focus,
        ]));
        let writes = state.sys.moved.len();
        let result = state.run_with_sibling(&hide, &guard, Some(&MinimizedSibling { request: sibling, hid: [7;5] }));
        assert_eq!(result.status == PASS, final_focus.is_some(), "a pre-raise view cannot replace the second post-raise proof");
        let elapsed = state.sys.now() - state.sys.unminimize_started.unwrap().1;
        assert!(elapsed > Duration::from_secs(1) && elapsed < MINIMIZE_COMPLETION_BUDGET);
        assert!(state.sys.unminimize_animated_reads.get() > 0);
        assert!(state.sys.sibling_reads.borrow().is_empty());
        assert_eq!(state.sys.sibling_attempts.get(), 1);
        assert_eq!(state.sys.moved.len(), writes + 1);
        assert_eq!(state.sys.minimize_writes.len(), 1);
        assert_eq!(state.sys.windows[&3].1, 10);
        assert_eq!(state.run(&launch_request(RELEASE_SPACES), &guard).status, PASS);
        assert_eq!(state.sys.windows[&1].1, 10);
    }
}

#[test]
fn yellow_sibling_must_be_the_exact_remembered_lease_and_correlated_read_descriptor() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    let mut hide = request(1, HIDE_MINIMIZED, 3);
    hide.epoch=1;hide.timeout_ms=3000;
    let mut original = request(3, READBACK, 3);
    original.epoch=1;original.timeout_ms=3000;
    assert_eq!(state.run(&original, &guard).status, PASS);
    state.sys.windows.get_mut(&1).unwrap().3 = true;
    for change in 0..14 {
        let mut candidate = original;
        match change {
            0 => candidate.group=[99;16], 1 => candidate.member=[99;16], 2 => candidate.lifetime=[99;16],
            3 => candidate.generation=[99;16], 4 => candidate.display=[99;16], 5 => candidate.native_space=[99;16],
            6 => candidate.birth+=1, 7 => candidate.pid+=1, 8 => candidate.epoch+=1, 9 => candidate.intent=[99;16],
            10 => candidate.operation=HIDE, 11 => candidate.frame.x+=1., 12 => candidate.native_id+=1, _ => {},
        };
        assert_ne!(state.run_with_sibling(&hide,&guard,Some(&MinimizedSibling {request: candidate, hid: [if change == 13 { 8 } else { 7 };5]})).status,PASS);
        assert!(state.sys.minimize_writes.is_empty());
        assert_eq!(state.sys.sibling_attempts.get(),0);
        assert_eq!(state.sys.windows[&1].1,10);
    }
}
#[test]
fn yellow_button_adoption_moves_the_minimized_window_before_removing_its_dock_item() {
    let (mut s, a) = setup();
    assert_eq!(s.run(&request(1, TRIAL, 1), &a).status, PASS);
    s.sys.windows.get_mut(&1).unwrap().3 = true;
    s.sys.windows.get_mut(&2).unwrap().3 = true; // A pre-existing Dock item is a bystander.
    let hidden = s.run(&request(1, HIDE_MINIMIZED, 2), &a);
    assert_eq!(hidden.status, PASS);
    assert_eq!(s.sys.minimize_writes, vec![(1, hidden.native_id, false)]);
    assert_ne!(hidden.native_id, 10, "the Dock item is removed only inside the hidden Space");
    assert!(s.sys.windows[&2].3 && s.sys.windows[&2].1 == 10);
    let back = s.run(&request(1, SHOW, 3), &a);
    assert_eq!(back.status, PASS);
    assert_eq!(s.sys.windows[&1].1, 10);
    assert!(!s.sys.windows[&1].3);
}

#[test]
fn missing_cg_row_uses_only_the_original_minimized_witness_on_each_side_of_the_move() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    let original = state.sys.windows[&1].0;
    state.sys.windows.get_mut(&1).unwrap().3 = true;
    state.sys.missing_minimized_descriptions = true;
    assert!(state.sys.surface(original).is_err(), "ordinary surface remains unavailable");
    assert!(state.sys.bind(original).is_err(), "no new binding to a minimized window");
    assert!(state.sys.see_minimized(1, original, &42, 10, 0).is_err(), "document witness cannot authorize the special read");
    state.sys.minimized_surface_observations.borrow_mut().clear();
    let result = state.run(&request(1, HIDE_MINIMIZED, 2), &guard);
    assert_eq!(result.status, PASS);
    let reads = state.sys.minimized_surface_observations.borrow().clone();
    assert_eq!(reads.first(), Some(&(1, 10, 0)), "before moving: exact home, no assumed parking Space");
    assert_eq!(reads.last(), Some(&(1, result.native_id, 10)), "after moving: exact hidden target and home exclusion");
    assert!(reads.iter().all(|read| *read == (1, 10, 0) || *read == (1, result.native_id, 10)));
    assert_eq!(state.sys.minimize_writes, vec![(1, result.native_id, false)]);
    assert!(state.sys.surface(original).is_ok(), "ordinary positive CG path must return after deminiaturization");
    assert_eq!(state.run(&request(1, SHOW, 3), &guard).status, PASS);
    assert_eq!(*state.sys.minimized_surface_observations.borrow(), reads, "normal SHOW never uses minimized proof");
}

#[test]
fn missing_cg_minimized_proof_loss_stops_before_the_next_write_and_retains_recovery() {
    for hidden in [false, true] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        state.sys.missing_minimized_descriptions = true;
        state.sys.unavailable_minimized_surface = Some(hidden);
        let writes = state.sys.moved.len();
        let result = state.run(&request(1, HIDE_MINIMIZED, 2), &guard);
        assert_ne!(result.status, PASS);
        assert!(state.sys.minimize_writes.is_empty(), "no Dock item removal without hidden proof");
        assert_eq!(state.sys.moved.len(), writes + usize::from(hidden));
        assert_eq!(!state.owned.is_empty(), hidden, "an issued move retains its original recovery lease");
        if hidden {
            state.sys.unavailable_minimized_surface = None;
            let returned = state.run(&launch_request(RELEASE_SPACES), &guard);
            assert_eq!((returned.status, returned.owned), (PASS, 0));
            assert!(state.sys.windows[&1].3 && state.sys.windows[&1].1 == 10);
            assert_eq!(state.sys.minimized_surface_observations.borrow().last(), Some(&(1, 10, 0)));
            assert!(state.sys.minimize_writes.is_empty(), "recovery preserves native minimization");
        }
    }
}

#[test]
fn missing_cg_after_clearing_minimized_never_completes_via_the_special_read() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    state.sys.windows.get_mut(&1).unwrap().3 = true;
    state.sys.missing_minimized_descriptions = true;
    state.sys.missing_unminimized_description = true;
    let result = state.run(&request(1, HIDE_MINIMIZED, 2), &guard);
    assert_ne!(result.status, PASS);
    assert!(state.failed && !state.owned.is_empty());
    assert_eq!(result.flags & HIDDEN, 0);
    assert_eq!(state.sys.minimize_writes.len(), 1, "never retry a state-changing write to obtain proof");
    assert_eq!(state.sys.now() - state.sys.unminimize_started.unwrap().1, MINIMIZE_COMPLETION_BUDGET);
    state.sys.missing_unminimized_description = false;
    let returned = state.run(&launch_request(RELEASE_SPACES), &guard);
    assert_eq!((returned.status, returned.owned), (PASS, 0));
    assert_eq!(state.sys.windows[&1].1, 10);
}

#[test]
fn failed_yellow_button_adoption_restores_membership_and_keeps_the_native_minimized_state() {
    let (mut s, a) = setup();
    assert_eq!(s.run(&request(1, TRIAL, 1), &a).status, PASS);
    s.sys.windows.get_mut(&1).unwrap().3 = true;
    s.sys.refuse_unminimize = true;
    assert_ne!(s.run(&request(1, HIDE_MINIMIZED, 2), &a).status, PASS);
    assert!(!s.owned.is_empty());
    let released = s.run(&launch_request(RELEASE_SPACES), &a);
    assert_eq!((released.status, released.owned), (PASS, 0));
    assert_eq!(s.sys.windows[&1].1, 10);
    assert!(s.sys.windows[&1].3);
    assert!(s.sys.minimize_writes.is_empty());
}

#[test]
fn yellow_completion_waits_for_the_original_ax_animation_without_reissuing_writes() {
    for unavailable in [false, true] {
        let (mut state, guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        state.sys.unminimize_observation_delay = Duration::from_millis(220);
        state.sys.unminimize_observation_unavailable = unavailable;
        let writes = state.sys.moved.len();
        let result = state.run(&request(1, HIDE_MINIMIZED, 2), &guard);
        assert_eq!(result.status, PASS);
        assert_eq!(result.flags & HIDDEN, HIDDEN);
        assert_eq!(state.sys.moved.len(), writes + 1);
        assert_eq!(state.sys.minimize_writes, vec![(1, result.native_id, false)]);
        let elapsed = state.sys.now() - state.sys.unminimize_started.unwrap().1;
        assert!(elapsed > DEADLINE && elapsed < MINIMIZE_COMPLETION_BUDGET);
        assert_eq!(state.run(&request(1, SHOW, 3), &guard).status, PASS);
        assert_eq!(state.sys.windows[&1].1, 10);
        assert_eq!(state.sys.minimize_writes.len(), 1);
    }
}

#[test]
fn unreadable_yellow_completion_retains_ownership_and_stops_at_its_observation_budget() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    state.sys.windows.get_mut(&1).unwrap().3 = true;
    state.sys.unminimize_observation_delay = MINIMIZE_COMPLETION_BUDGET;
    state.sys.unminimize_observation_unavailable = true;
    let writes = state.sys.moved.len();
    let result = state.run(&request(1, HIDE_MINIMIZED, 2), &guard);
    assert_eq!((result.status, result.detail), (UNKNOWN, Why::AXCannotComplete as u32));
    assert!(state.failed && !state.owned.is_empty());
    assert_eq!(result.flags & HIDDEN, 0);
    assert_eq!(state.sys.moved.len(), writes + 1);
    assert_eq!(state.sys.minimize_writes.len(), 1);
    assert_eq!(state.sys.now() - state.sys.unminimize_started.unwrap().1, MINIMIZE_COMPLETION_BUDGET);
    state.sys.unminimize_started = None; // The same original object becomes readable again.
    let returned = state.run(&launch_request(RELEASE_SPACES), &guard);
    assert_eq!((returned.status, returned.owned), (PASS, 0));
    assert_eq!(state.sys.windows[&1].1, 10);
    assert_eq!(state.sys.minimize_writes.len(), 1);
}

#[test]
fn yellow_completion_observes_an_internal_extra_membership_but_never_accepts_a_managed_one() {
    for managed in [false, true] {
        let (mut state, guard) = setup();
        if managed {
            state.sys.managed_roster = vec![
                Desktop { display: [5; 16], uuid: [6; 16], id: 10, kind: 0, current: 1 },
                Desktop { display: [5; 16], uuid: [7; 16], id: 200, kind: 0, current: 0 },
            ];
        }
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        state.sys.unminimize_extra_space = Some((200, Duration::from_millis(220)));
        let writes = state.sys.moved.len();
        let result = state.run(&request(1, HIDE_MINIMIZED, 2), &guard);
        let elapsed = state.sys.now() - state.sys.unminimize_started.unwrap().1;
        if managed {
            assert_eq!((result.status, result.detail), (UNKNOWN, Why::Membership as u32));
            assert_eq!(result.flags & HIDDEN, 0);
            assert!(elapsed < DEADLINE && state.failed && !state.owned.is_empty());
        } else {
            assert_eq!(result.status, PASS);
            assert_eq!(result.flags & HIDDEN, HIDDEN);
            assert!(elapsed >= Duration::from_millis(220) && elapsed < MINIMIZE_COMPLETION_BUDGET);
            assert_eq!(state.sys.spaces(1, 1).unwrap(), Rows::from([result.native_id]));
        }
        assert_eq!(state.sys.moved.len(), writes + 1);
        assert_eq!(state.sys.minimize_writes.len(), 1);
        state.sys.unminimize_extra_space = None;
        let released = state.run(&launch_request(RELEASE_SPACES), &guard);
        assert_eq!((released.status, released.owned), (PASS, 0));
        assert_eq!(state.sys.windows[&1].1, 10);
    }
}

#[test]
fn active_deminimize_includes_the_native_animation_and_two_complete_read_costs() {
    let (mut state, guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    state.sys.windows.get_mut(&1).unwrap().3 = true;
    state.sys.unminimize_extra_space = Some((200, Duration::from_millis(600)));
    state.sys.unminimize_observation_delay = Duration::from_millis(600);
    state.sys.unminimize_read_cost = Duration::from_millis(20);
    let moves = state.sys.moved.len();
    let result = state.run(&request(1, HIDE_MINIMIZED, 2), &guard);
    let elapsed = state.sys.now() - state.sys.unminimize_started.unwrap().1;
    assert_eq!(result.status, PASS);
    assert_eq!(result.flags & HIDDEN, HIDDEN);
    assert!(state.sys.unminimize_animated_reads.get() > 0);
    assert!(elapsed > AX_OBSERVATION_BUDGET && elapsed < MINIMIZE_COMPLETION_BUDGET);
    assert_eq!(state.sys.spaces(1, 1).unwrap(), Rows::from([result.native_id]));
    let original = &state.owned[&state.sys.windows[&1].0];
    let settled = state.sys.see(original.lease.window, &original.witness).unwrap();
    assert!(!settled.visible && settled.rect == original.original);
    assert_eq!(state.sys.moved.len(), moves + 1);
    assert_eq!(state.sys.minimize_writes.len(), 1);
    let released = state.run(&launch_request(RELEASE_SPACES), &guard);
    assert_eq!((released.status, released.owned), (PASS, 0));
}

#[test]
fn macos_pulling_an_unminimized_window_home_is_never_reported_as_hidden() {
    let (mut s, a) = setup();
    assert_eq!(s.run(&request(1, TRIAL, 1), &a).status, PASS);
    s.sys.windows.get_mut(&1).unwrap().3 = true;
    s.sys.unminimize_returns_to_desktop = true;
    let writes = s.sys.moved.len();
    let hidden = s.run(&request(1, HIDE_MINIMIZED, 2), &a);
    assert_eq!((hidden.status, hidden.detail), (UNKNOWN, Why::Membership as u32));
    assert_eq!(hidden.flags & HIDDEN, 0);
    assert!(s.failed && !s.owned.is_empty());
    assert_eq!(s.sys.moved.len(), writes + 1);
    assert_eq!(s.sys.minimize_writes.len(), 1);
    assert!(s.sys.now() - s.sys.unminimize_started.unwrap().1 < MINIMIZE_COMPLETION_BUDGET);
    let released = s.run(&launch_request(RELEASE_SPACES), &a);
    assert_eq!((released.status, released.owned), (PASS, 0));
    assert!(s.slots.is_empty());
    assert_eq!(s.sys.windows[&1].1, 10);
}

#[test]
fn initial_home_observations_have_a_budget_separate_from_space_move_acknowledgement() {
    for (cost, empty, should_move) in [(200, 0, true), (200, 1, true), (300, 1, false)] {
        let (mut s, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        s.sys.initial_empty_memberships.set(empty);
        // Charge the actual synchronous observation cost, including a first
        // empty registration where present. No write is repeated.
        s.sys.probe_read_costs = vec![Duration::from_millis(cost); empty as usize + 2].into();
        let began = s.sys.now();
        let result = s.run(&launch_request(LAUNCH), &guard);
        assert!(s.sys.now() - began > DEADLINE);
        assert_eq!(s.sys.probe_closes, 1);
        assert_eq!(result.owned, 0);
        if should_move {
            assert_eq!(result.status, PASS);
            assert_eq!(s.sys.moved, vec![(Route::Bridge, 77, 101, 7), (Route::Bridge, 77, 10, 15)]);
            assert_eq!(s.sys.destroyed, vec![101]);
            assert_eq!(s.route, Some(Route::Bridge));
        } else {
            // Even two positive final reads cannot qualify when their total
            // observation exceeds the dedicated initial-discovery deadline.
            assert_eq!((result.status, result.detail), (UNKNOWN, Why::Membership as u32));
            assert!(s.sys.moved.is_empty() && s.sys.destroyed.is_empty() && s.route.is_none());
            assert_eq!(s.sys.next, 100);
        }
        assert_eq!(s.sys.spaces, Rows::from([10]));
    }
}

#[test]
fn canary_frontmost_gap_requires_original_visible_receiver_and_two_fresh_focus_reads() {
    let (mut state, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    state.sys.probe_read_focus.extend([(1, 0), (0, -25204), (1, 0), (1, 0)]);
    state.sys.probe_gap_windows.extend([0, 1, 0, 0]);
    let result = state.run(&launch_request(LAUNCH), &guard);
    assert_eq!((result.status, result.owned), (PASS, 0));
    assert_eq!(state.sys.probe_reads_before_first_move, Some(4));
    assert_eq!(state.sys.probe_closes, 1);
}

#[test]
fn canary_frontmost_gap_rejects_missing_original_scope_and_a_second_incomplete_read() {
    for (focus, receivers) in [
        (vec![(0, -25204)], vec![1]),                       // no prior confirmed home
        (vec![(1, 0), (0, -25204)], vec![0, 999]),         // unowned/unreadable receiver
        (vec![(1, 0), (1, -25204)], vec![0, 1]),           // contradictory positive focus
        (vec![(1, 0), (0, -25212)], vec![0, 1]),           // other AX error
        (vec![(1, 0), (0, -25204), (0, -25204)], vec![0, 1, 1]), // repeated same gap
        (vec![(1, 0), (0, -25204), (0, -25204)], vec![0, 1, 0]), // subsequent Finder gap
        (vec![(1, 0), (0, -25204), (0, 0)], vec![0, 1, 0]),      // original object changed
    ] {
        let (mut state, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        state.sys.probe_read_focus.extend(focus);
        state.sys.probe_gap_windows.extend(receivers);
        let result = state.run(&launch_request(LAUNCH), &guard);
        assert_ne!(result.status, PASS);
        assert!(state.sys.moved.is_empty() && state.route.is_none());
        assert_eq!(state.sys.probe_closes, 1);
    }
}

#[test]
fn canary_frontmost_recovery_keeps_original_deadline_and_both_windows_at_the_same_home() {
    for fault in ["late", "otherHome", "unavailableAfterGap"] {
        let (mut state, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        state.sys.probe_read_focus.extend([(1, 0), (0, -25204), (1, 0), (1, 0)]);
        state.sys.probe_gap_windows.extend([0, 1, 0, 0]);
        match fault {
            "late" => state.sys.probe_read_costs.extend([Duration::ZERO, Duration::ZERO, Duration::from_millis(651)]),
            "otherHome" => state.sys.windows.get_mut(&1).unwrap().1 = 99,
            _ => state.sys.probe_read_homes.extend([10, 10, 0]),
        }
        let result = state.run(&launch_request(LAUNCH), &guard);
        assert_ne!(result.status, PASS, "{fault}");
        assert!(state.sys.moved.is_empty() && state.route.is_none());
        assert_eq!(state.sys.probe_closes, 1);
    }
}

#[test]
fn a_missing_retained_desktop_role_requires_two_new_complete_home_reads() {
    for route in [Route::Classic, Route::Bridge] {
        for complete_before_gap in [false, true] {
            let (mut s, mut guard) = setup();
            guard.approved = Some(route);
            let originals = s.sys.windows.clone();
            if complete_before_gap { s.sys.probe_read_focus.push_back((1, 0)); }
            s.sys.probe_read_focus.extend([(0, -25204), (1, 0), (1, 0)]);
            let result = s.run(&launch_request(LAUNCH), &guard);
            assert_eq!((result.status, result.owned, result.native_id), (PASS, 0, 10));
            // A complete sample from before the transport gap cannot combine
            // with its first recovered sample to authorize the initial move.
            assert_eq!(s.sys.probe_reads_before_first_move, Some(if complete_before_gap { 4 } else { 3 }));
            assert_eq!(s.sys.moved, vec![(route, 77, 101, 7), (route, 77, 10, 15)]);
            assert_eq!(s.sys.destroyed, vec![101]);
            for op in [launch::PanelOp::Prepare, launch::PanelOp::Open, launch::PanelOp::Close] {
                assert_eq!(s.sys.probe_operations.iter().filter(|seen| **seen == op).count(), 1);
            }
            assert!(originals.iter().all(|(number, state)| s.sys.windows.get(number) == Some(state)));
            assert!(!s.sys.windows.contains_key(&77));
            assert_eq!(s.route, Some(route));
        }
    }
}

#[test]
fn missing_desktop_role_does_not_mask_changed_or_unknown_focus() {
    // (0, 0) represents a positive original-focus mismatch or an unclassified
    // failure. A default receipt, another AX error, and contradictory flags must
    // never be treated as the narrowly classified missing-role observation.
    for refused in [(0, 0), (0, -25202), (1, -25204), (2, 0)] {
        let (mut s, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        s.sys.probe_read_focus.extend([(0, -25204), refused, (1, 0), (1, 0)]);
        let began = s.sys.now();
        let result = s.run(&launch_request(LAUNCH), &guard);
        assert_eq!((result.status, result.detail), (UNKNOWN, Why::ProbeFocus as u32));
        assert!(s.sys.now() - began < Duration::from_millis(100));
        assert!(s.sys.moved.is_empty() && s.sys.destroyed.is_empty() && s.route.is_none());
        assert_eq!(s.sys.probe_closes, 1);
        assert_eq!(s.sys.next, 100);
    }
}

#[test]
fn missing_desktop_role_cannot_hide_changed_canary_identity_or_ambiguous_membership() {
    for conflict in 0..4 {
        let (mut s, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        s.sys.probe_read_focus.push_back((0, -25204));
        let original = Window { number: 77, pid: std::process::id() as i32, birth: 123 };
        s.sys.probe_read_window = match conflict {
            0 => Some(Window { number: 78, ..original }),
            1 => Some(Window { birth: 124, ..original }),
            2 => Some(Window { pid: original.pid + 1, ..original }),
            _ => None,
        };
        s.sys.ambiguous_panel_membership = conflict == 3;
        let result = s.run(&launch_request(LAUNCH), &guard);
        assert_eq!(result.status, UNKNOWN);
        let expected = if conflict == 3 { Why::Membership } else { Why::ProbeFocus };
        assert_eq!(result.detail, expected as u32);
        assert!(s.sys.moved.is_empty() && s.sys.destroyed.is_empty() && s.route.is_none());
        assert_eq!(s.sys.probe_operations.iter().filter(|op| **op == launch::PanelOp::Open).count(), 1);
        assert_eq!(s.sys.next, 100);
    }
}

#[test]
fn a_role_gap_cannot_erase_a_positive_home_change_between_current_displays() {
    for samples in [
        vec![(10, 1, 0), (11, 0, -25204), (11, 1, 0), (11, 1, 0)],
        vec![(10, 0, -25204), (11, 1, 0), (11, 1, 0)],
        vec![(10, 1, 0), (10, 0, -25204), (11, 1, 0), (11, 1, 0)],
        vec![(10, 0, -25204), (11, 0, -25204), (11, 1, 0), (11, 1, 0)],
    ] {
        let (mut s, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        let home = s.sys.desktops(1).unwrap()[0];
        s.sys.managed_roster = vec![home, Desktop { display: [7; 16], uuid: [8; 16], id: 11, ..home }];
        s.sys.spaces.insert(11);
        // Both homes belong to the baseline. A positive move between them is a
        // conflict even when the first or both role observations were missing.
        // Reset only the complete-proof streak, never the observed home identity.
        s.sys.probe_read_homes.extend(samples.iter().map(|sample| sample.0));
        s.sys.probe_read_focus.extend(samples.iter().map(|sample| (sample.1, sample.2)));
        let result = s.run(&launch_request(LAUNCH), &guard);
        assert_eq!((result.status, result.detail, result.owned), (UNKNOWN, Why::Scope as u32, 0));
        assert!(s.sys.moved.is_empty() && s.sys.destroyed.is_empty() && s.route.is_none());
        assert_eq!(s.sys.probe_closes, 1);
        assert_eq!(s.sys.probe_operations.iter().filter(|op| **op == launch::PanelOp::Open).count(), 1);
        assert_eq!(s.sys.spaces, Rows::from([10, 11]));
        assert_eq!(s.sys.next, 100);
    }
}

#[test]
fn persistent_missing_desktop_role_exhausts_only_the_original_home_budget() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    s.sys.probe_read_focus = vec![(0, -25204); 1000].into();
    let began = s.sys.now();
    let result = s.run(&launch_request(LAUNCH), &guard);
    assert_eq!((result.status, result.detail), (UNKNOWN, Why::Membership as u32));
    assert!(s.sys.now() - began >= Duration::from_millis(650));
    assert!(s.sys.now() - began < Duration::from_millis(656));
    assert!(s.sys.moved.is_empty() && s.sys.destroyed.is_empty() && s.route.is_none());
    assert!(s.launch.as_ref().is_some_and(|run| !run.cleaned));
    assert_eq!(s.sys.probe_closes, 0);
    // An unreadable focus is not permission to close. A later explicit cleanup
    // must establish the original focus before closing this same owned panel.
    s.sys.probe_read_focus.clear();
    let cleaned = s.run(&launch_request(CLEAN_LAUNCH), &guard);
    assert_eq!((cleaned.status, cleaned.owned), (PASS, 0));
    assert_eq!(s.sys.probe_closes, 1);
    assert_eq!(s.sys.probe_operations.iter().filter(|op| **op == launch::PanelOp::Open).count(), 1);
    assert!(s.sys.moved.is_empty() && s.route.is_none());
}

#[test]
fn one_over_budget_panel_read_never_gets_a_new_home_discovery_deadline() {
    for focus in [(1, 0), (0, -25204)] {
        let (mut s, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        s.sys.probe_read_focus.push_back(focus);
        s.sys.probe_read_costs.push_back(Duration::from_millis(651));
        let result = s.run(&launch_request(LAUNCH), &guard);
        assert_eq!((result.status, result.detail, result.owned), (UNKNOWN, Why::Membership as u32, 0));
        assert!(s.sys.moved.is_empty() && s.sys.destroyed.is_empty() && s.route.is_none());
        // Exactly one discovery read, then three focus observations in cleanup;
        // its pre-close main-queue barrier needs only the retained panel identity.
        // the expired observation cannot start another discovery attempt.
        assert_eq!(s.sys.probe_operations.iter().filter(|op| **op == launch::PanelOp::Read).count(), 4);
        assert_eq!(s.sys.probe_operations.iter().filter(|op| **op == launch::PanelOp::Identity).count(), 1);
        assert_eq!(s.sys.probe_closes, 1);
        assert_eq!(s.sys.probe_operations.iter().filter(|op| **op == launch::PanelOp::Open).count(), 1);
        assert_eq!(s.sys.next, 100);
    }
}

#[test]
fn unknown_or_ambiguous_initial_home_never_creates_a_space() {
    for (empty, ambiguous) in [(u32::MAX, false), (0, true)] {
        let (mut s, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        s.sys.initial_empty_memberships.set(empty);
        s.sys.ambiguous_panel_membership = ambiguous;
        let result = s.run(&launch_request(LAUNCH), &guard);
        assert_eq!((result.status, result.detail, result.owned), (UNKNOWN, Why::Membership as u32, 0));
        assert!(s.sys.moved.is_empty() && s.sys.destroyed.is_empty() && s.route.is_none());
        assert_eq!(s.sys.next, 100);
        assert_eq!(s.sys.probe_closes, 1);
        assert_eq!(s.sys.spaces, Rows::from([10]));
    }
}

#[test]
fn one_transient_canary_read_reuses_the_original_without_replaying_any_move() {
    for route in [Route::Classic, Route::Bridge] {
        let (mut s, mut guard) = setup();
        guard.approved = Some(route);
        s.sys.binding_faults.borrow_mut().push_back(Why::Readback);
        let result = s.run(&launch_request(LAUNCH), &guard);
        assert_eq!((result.status, result.owned, result.native_id), (PASS, 0, 10));
        assert_eq!(s.sys.moved, vec![(route, 77, 101, 7), (route, 77, 10, 15)]);
        assert_eq!(s.sys.probe_closes, 1);
        assert_eq!(s.sys.destroyed, vec![101]);
        assert_eq!(s.run(&request(1, HEALTH, 3), &guard).status, PASS);
    }
}

#[test]
fn repeated_canary_readback_or_changed_identity_cannot_arm_a_route() {
    for faults in [vec![Why::Readback, Why::Readback], vec![Why::Identity],
                   vec![Why::Readback, Why::Identity]] {
        let (mut s, mut guard) = setup();
        guard.approved = Some(Route::Classic);
        s.sys.binding_faults.borrow_mut().extend(faults);
        let result = s.run(&launch_request(LAUNCH), &guard);
        assert_ne!(result.status, PASS);
        assert!(s.route.is_none() && s.sys.moved.is_empty());
    }
}

#[test]
fn approved_launch_arms_only_its_evidence_route_after_its_own_canary_dies() {
    for route in [Route::Classic, Route::Bridge] {
        let (mut s, mut guard) = setup();
        let passive = s.run(&request(1, PROBE, 8), &guard);
        assert_eq!(passive.status, UNKNOWN);
        assert_eq!(s.run(&launch_request(LAUNCH), &guard).status, UNSUPPORTED);
        assert!(s.sys.moved.is_empty() && !s.sys.opened_probe);
        guard.approved = Some(route);
        let result = s.run(&launch_request(LAUNCH), &guard);
        assert_eq!(
            (result.status, result.owned, result.native_id),
            (PASS, 0, 10)
        );
        assert_eq!(
            result.flags,
            CG_VALID | MEMBERSHIP_VALID | HEALTHY | PROBE_CLEAN_FLAGS
        );
        assert_eq!(s.sys.moved, vec![(route, 77, 101, 7), (route, 77, 10, 15)]);
        assert_eq!(s.sys.destroyed, vec![101]);
        assert_eq!(s.sys.probe_closes, 1);
        assert!(!s.sys.windows.contains_key(&77));
        assert_eq!(s.run(&request(1, HEALTH, 3), &guard).status, PASS);
        assert_eq!(s.run(&launch_request(LAUNCH), &guard).status, FAIL);
        assert_eq!(s.sys.moved.len(), 2);
    }
}
#[test]
fn unrelated_raw_spaces_do_not_own_or_block_our_canary_and_window_return() {
    for during_create in [true, false] {
        let (mut s, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        let originals = s.sys.windows.clone();
        if during_create { s.sys.unrelated_space_on_create = Some(900); }
        else { s.sys.unrelated_space_on_destroy = Some(900); }
        let launched = s.run(&launch_request(LAUNCH), &guard);
        assert_eq!((launched.status, launched.owned), (PASS, 0));
        assert_eq!(s.sys.spaces, Rows::from([10, 900]));
        assert_eq!(s.sys.moved, vec![(Route::Bridge, 77, 101, 7), (Route::Bridge, 77, 10, 15)]);
        assert_eq!(s.sys.destroyed, vec![101]);
        assert!(originals.iter().all(|(n, w)| s.sys.windows.get(n) == Some(w)));

        s.sys.unrelated_space_on_create = None;
        s.sys.unrelated_space_on_destroy = None;
        assert_eq!(s.run(&request(1, HIDE, 2), &guard).status, PASS);
        s.sys.spaces.remove(&900);
        s.sys.spaces.insert(901);
        let released = s.run(&launch_request(RELEASE_SPACES), &guard);
        assert_eq!((released.status, released.owned), (PASS, 0));
        assert_eq!(s.sys.spaces, Rows::from([10, 901]));
        assert_eq!(s.sys.destroyed, vec![101, 102]);
        assert!(originals.iter().all(|(n, w)| s.sys.windows.get(n) == Some(w)));
    }
}
#[test]
fn owned_space_requires_observed_absence_even_after_canary_return_and_close() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    s.sys.defer_space_destroy = true;
    s.sys.unrelated_space_on_destroy = Some(900);
    let waiting = s.run(&launch_request(LAUNCH), &guard);
    assert_eq!((waiting.status, waiting.detail), (UNKNOWN, Why::Cleanup as u32));
    assert!(waiting.owned > 0 && s.route.is_none());
    assert_eq!(s.sys.probe_closes, 1);
    assert_eq!(s.sys.destroyed, vec![101]);
    assert!(!s.sys.windows.contains_key(&77));
    assert!(s.sys.spaces.contains(&101) && !s.slots.is_empty());
    assert_ne!(s.run(&request(1, HIDE, 2), &guard).status, PASS);

    // The one issued destroy completes; its observation clears only our debt.
    s.sys.spaces.remove(&101);
    let closed = s.run(&launch_request(CLEAN_LAUNCH), &guard);
    assert_eq!((closed.status, closed.owned), (PASS, 0));
    assert_eq!(s.sys.probe_closes, 1);
    assert_eq!(s.sys.destroyed, vec![101]);
    assert_eq!(s.sys.spaces, Rows::from([10, 900]));
    assert!(s.route.is_none() && s.slots.is_empty());
}
#[test]
fn cleanup_waits_for_delayed_probe_close_without_reissuing_or_arming_backend() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    s.sys.defer_probe_close = true;
    let waiting = s.run(&launch_request(LAUNCH), &guard);
    assert_eq!(waiting.status, UNKNOWN);
    assert!(waiting.owned > 0 && s.route.is_none());
    assert_ne!(s.run(&request(1, HIDE, 4), &guard).status, PASS);
    assert_eq!(s.sys.probe_closes, 1);
    assert!(s.sys.destroyed.is_empty() && s.sys.spaces.contains(&101));
    s.sys.windows.remove(&77);
    let closed = s.run(&launch_request(CLEAN_LAUNCH), &guard);
    assert_eq!((closed.status, closed.owned), (PASS, 0));
    assert_eq!(closed.flags & PROBE_CLEAN_FLAGS, PROBE_CLEAN_FLAGS);
    assert_eq!(closed.flags & HEALTHY, 0);
    assert_eq!(s.sys.probe_closes, 1);
    assert_eq!(s.sys.moved.len(), 2);
    assert_eq!(s.sys.destroyed, vec![101]);
    assert!(s.route.is_none());
}
#[test]
fn windowserver_close_lag_keeps_owned_space_and_only_cleanup_can_release_it() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    s.sys.cg_keeps_closed_probe = true;
    let result = s.run(&launch_request(LAUNCH), &guard);
    assert_eq!(result.status, UNKNOWN);
    assert_eq!(s.sys.probe_closes, 1);
    assert!(!s.sys.windows.contains_key(&77));
    assert!(s.sys.spaces.contains(&101) && s.sys.destroyed.is_empty() && s.route.is_none());
    s.sys.cg_keeps_closed_probe = false;
    assert_eq!(s.run(&launch_request(CLEAN_LAUNCH), &guard).status, PASS);
    assert_eq!(s.sys.probe_closes, 1);
    assert_eq!(s.sys.destroyed, vec![101]);
    assert!(s.route.is_none());
}
#[test]
fn canary_close_observes_unsettled_cg_then_two_complete_absence_reads() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    s.sys.probe_absence_failures.set(2);
    let result = s.run(&launch_request(LAUNCH), &guard);
    assert_eq!((result.status, result.owned), (PASS, 0));
    assert_eq!(s.sys.probe_absence_reads.get(), 4);
    assert_eq!(s.sys.probe_closes, 1);
    assert_eq!(s.sys.moved, vec![(Route::Bridge, 77, 101, 7), (Route::Bridge, 77, 10, 15)]);
    assert_eq!(s.sys.destroyed, vec![101]);
    assert_eq!(s.route, Some(Route::Bridge));
}
#[test]
fn launch_observes_a_delayed_space_destruction_within_the_close_budget() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    s.sys.stale_destroy_reads.set(50); // 200 ms, longer than a normal move acknowledgement
    let began = s.sys.now();
    let result = s.run(&launch_request(LAUNCH), &guard);
    assert_eq!((result.status, result.owned), (PASS, 0));
    assert!(s.sys.now() - began < launch::CLOSE_CONFIRMATION_BUDGET);
    assert_eq!(s.sys.probe_absence_reads.get(), 2);
    assert_eq!(s.sys.probe_closes, 1);
    assert_eq!(s.sys.destroyed, vec![101]);
    assert!(s.slots.is_empty() && s.route == Some(Route::Bridge));
}
#[test]
fn canary_close_allows_two_slow_appkit_observations_without_resending_close() {
    for ms in [0, 155, 295] {
        let (mut s, mut guard) = setup();
        guard.approved = Some(Route::Bridge);
        s.sys.after_close_read_cost = Duration::from_millis(ms);
        let began = s.sys.now();
        let result = s.run(&launch_request(LAUNCH), &guard);
        let elapsed = s.sys.now() - began;
        assert_eq!((result.status, result.owned), (PASS, 0));
        assert_eq!(s.sys.probe_absence_reads.get(), 2);
        assert_eq!(s.sys.probe_closes, 1);
        assert_eq!(s.sys.destroyed, vec![101]);
        assert!(elapsed >= s.sys.after_close_read_cost * 2);
        assert!(elapsed < s.sys.after_close_read_cost * 2 + DEADLINE);
    }
}
#[test]
fn launch_close_does_not_restart_the_budget_after_a_slow_read() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    s.sys.after_close_read_cost = Duration::from_millis(280);
    s.sys.stale_destroy_reads.set(45);
    let result = s.run(&launch_request(LAUNCH), &guard);
    assert_eq!((result.status, result.detail), (UNKNOWN, Why::Cleanup as u32));
    assert!(s.route.is_none());
    assert_eq!(s.sys.destroyed, vec![101]);
    s.sys.after_close_read_cost = Duration::ZERO;
    assert_eq!(s.run(&launch_request(CLEAN_LAUNCH), &guard).status, PASS);
    assert_eq!(s.sys.probe_closes, 1);
    assert_eq!(s.sys.destroyed, vec![101]);
    assert!(s.route.is_none());
}
#[test]
fn canary_close_unknown_reaches_fixed_deadline_and_retains_space_for_cleanup() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    s.sys.probe_absence_failures.set(u32::MAX);
    let began = s.sys.now();
    let result = s.run(&launch_request(LAUNCH), &guard);
    assert_eq!((result.status, result.detail), (UNKNOWN, Why::Readback as u32));
    assert!(s.sys.now() - began >= launch::CLOSE_CONFIRMATION_BUDGET);
    assert!(s.sys.now() - began < launch::CLOSE_CONFIRMATION_BUDGET + DEADLINE);
    assert!(result.owned > 0 && s.route.is_none());
    assert_eq!(s.sys.probe_closes, 1);
    assert_eq!(s.sys.moved.len(), 2);
    assert!(s.sys.destroyed.is_empty() && s.sys.spaces.contains(&101));
    s.sys.probe_absence_failures.set(0);
    let reads = s.sys.probe_absence_reads.get();
    let clean = s.run(&launch_request(CLEAN_LAUNCH), &guard);
    assert_eq!((clean.status, clean.owned), (PASS, 0));
    assert_eq!(s.sys.probe_absence_reads.get() - reads, 2);
    assert_eq!(s.sys.probe_closes, 1);
    assert_eq!(s.sys.moved.len(), 2);
    assert_eq!(s.sys.destroyed, vec![101]);
    assert!(s.route.is_none());
}
#[test]
fn reordering_managed_spaces_retains_ownership_until_original_order_returns() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    let home = s.sys.desktops(1).unwrap()[0];
    s.sys.managed_roster = vec![
        home,
        Desktop {
            id: 11,
            uuid: [8; 16],
            current: 0,
            ..home
        },
    ];
    s.sys.spaces.insert(11);
    s.sys.reverse_managed_after_hide = true;
    assert_eq!(s.run(&launch_request(LAUNCH), &guard).status, UNKNOWN);
    assert_eq!(s.sys.moved.len(), 1);
    assert!(s.sys.destroyed.is_empty() && s.route.is_none());
    s.sys.reverse_managed_after_hide = false;
    assert_eq!(s.run(&launch_request(CLEAN_LAUNCH), &guard).status, PASS);
    assert!(s.route.is_none());
    assert_eq!(s.sys.spaces, Rows::from([10, 11]));
}
#[test]
fn launch_never_accepts_a_caller_window_or_acquires_a_different_evidence_route() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Classic);
    let mut forged = launch_request(LAUNCH);
    forged.window = 2;
    assert_eq!(s.run(&forged, &guard).status, FAIL);
    let noop = s.run(&launch_request(CLEAN_LAUNCH), &guard);
    assert_eq!((noop.status, noop.owned), (PASS, 0));
    assert!(!s.sys.opened_probe && s.sys.moved.is_empty() && s.sys.destroyed.is_empty());
    guard.approved = Some(Route::Bridge);
    assert_ne!(s.run(&launch_request(CLEAN_LAUNCH), &guard).status, PASS);
}

#[test]
fn changing_external_focus_stops_launch_and_only_original_owner_can_clean_the_canary() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    s.sys.lose_focus_on_hide = true;
    let failed = s.run(&launch_request(LAUNCH), &guard);
    assert_ne!(failed.status, PASS);
    assert!(failed.owned > 0 && s.route.is_none());
    let writes = s.sys.moved.len();
    guard.approved = Some(Route::Classic);
    assert_ne!(s.run(&launch_request(CLEAN_LAUNCH), &guard).status, PASS);
    assert_eq!(s.sys.moved.len(), writes);
    // Independently observed return to the original focus, with no input or activation by the backend.
    s.sys.focus_changed = false;
    s.sys.lose_focus_on_hide = false;
    guard.approved = Some(Route::Bridge);
    let cleaned = s.run(&launch_request(CLEAN_LAUNCH), &guard);
    assert_eq!((cleaned.status, cleaned.owned), (PASS, 0));
    assert_eq!(cleaned.flags & PROBE_CLEAN_FLAGS, PROBE_CLEAN_FLAGS);
    assert!(s.sys.moved.iter().all(|row| row.1 == 77));
    assert!(!s.sys.windows.contains_key(&77) && s.route.is_none());
}
#[test]
fn release_after_host_loss_cleans_the_original_canary_without_focus_or_route_qualification() {
    let (mut s, mut guard) = setup();
    guard.approved = Some(Route::Bridge);
    s.sys.lose_focus_on_hide = true;
    assert_ne!(s.run(&launch_request(LAUNCH), &guard).status, PASS);
    assert!(s.sys.focus_changed && !s.owned.is_empty());
    // A stale foreground's AX read could take longer than a main-call budget.
    // Physical return needs our retained panel identity, not that unrelated read.
    s.sys.probe_read_focus = vec![(0, -25204); 8].into();
    s.sys.probe_read_costs = vec![Duration::from_millis(335); 8].into();
    let reads = s.sys.probe_operations.len();
    let released = s.run(&launch_request(RELEASE_SPACES), &guard);
    assert_eq!((released.status, released.owned), (PASS, 0));
    assert_eq!(released.flags & (HEALTHY | OWNED), 0);
    assert!(s.sys.focus_changed, "cleanup must not steal focus back from the user");
    assert_eq!(s.sys.probe_read_focus.len(), 8);
    assert_eq!(s.sys.probe_read_costs.len(), 8);
    assert!(s.sys.probe_operations[reads..].iter().all(|op|
        matches!(op, launch::PanelOp::Identity | launch::PanelOp::Close)));
    assert!(s.owned.is_empty() && s.slots.is_empty() && s.route.is_none());
    assert!(s.sys.moved.iter().all(|row| row.1 == 77));
    assert!(!s.sys.windows.contains_key(&77));
    assert_eq!(s.sys.spaces, Rows::from([10]));
    assert_ne!(s.run(&request(1, HIDE, 9), &guard).status, PASS);
}

#[test]
fn owner_return_aborts_partial_intent_and_requires_two_matching_reads_after_dispatch() {
    for (durable,settled) in [(false,0),(true,1),(true,2)] {
        let (mut state, mut guard) = setup();
        guard.original_ticket=Some((22,1));
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        state.sys.owner_prepare_durable = durable;
        let mut r = request(1,HIDE_MINIMIZED,2);
        r.epoch=1;r.timeout_ms=3000;
        assert_eq!(state.prepare_original_owner_return(&r,22,&[7;5],&guard).is_ok(),durable);
        assert_eq!(state.sys.owner_persisted.get(),Some((22,r.intent,Lease::from(&r).unwrap().window)));
        assert!(state.seal_original_owner_return(&r,23,&guard).is_err());
        let mut wrong=r;wrong.intent=[12;16];
        assert!(state.seal_original_owner_return(&wrong,22,&guard).is_err());
        if !durable {
            assert!(state.seal_original_owner_return(&r,22,&guard).is_err());
            assert_eq!(state.run(&launch_request(RELEASE_SPACES),&guard).status,PASS);
            assert!(!state.owes_owner_visibility()&&state.sys.minimize_writes.is_empty());
            continue;
        }
        state.seal_original_owner_return(&r,22,&guard).unwrap();
        state.sys.hide_original_owner(&state.owner_return.as_ref().unwrap().token, &guard).unwrap();
        let blocked=state.run(&request(1,HIDE_MINIMIZED,3),&guard);
        assert_eq!((blocked.status,blocked.flags&OWNED,blocked.owned),(UNKNOWN,OWNED,1));
        assert!(state.seal_original_owner_return(&r,22,&guard).is_err());
        guard.ok.set(false);
        let revoked=state.run(&launch_request(RELEASE_SPACES),&guard);
        assert_eq!((revoked.status,revoked.owned),(CANCELLED,1));
        guard.ok.set(true);
        for observations in [[0,0],[1,2],[2,1]] {
            *state.sys.owner_return_reads.borrow_mut()=observations.into();
            let release=state.run(&launch_request(RELEASE_SPACES),&guard);
            assert_eq!((release.status,release.owned),(UNKNOWN,1));
        }
        *state.sys.owner_return_reads.borrow_mut()=[settled,settled].into();
        let released=state.run(&launch_request(RELEASE_SPACES),&guard);
        assert_eq!((released.status,released.flags&OWNED,released.owned),(PASS,0,0));
        assert!(state.sys.minimize_writes.is_empty());
    }
}

#[test]
fn owner_return_refuses_other_lease_new_input_and_unassociated_cold_marker() {
    let (mut state,mut guard)=setup();
    guard.original_ticket=Some((11,1));
    assert_eq!(state.run(&request(1,TRIAL,1),&guard).status,PASS);
    state.sys.windows.get_mut(&1).unwrap().3=true;
    let mut r=request(1,HIDE_MINIMIZED,2);r.epoch=1;r.timeout_ms=3000;
    assert!(state.prepare_original_owner_return(&r,0,&[7;5],&guard).is_err());
    assert!(state.prepare_original_owner_return(&r,11,&[8;5],&guard).is_err());
    let mut wrong=r;wrong.lifetime=[44;16];
    assert!(state.prepare_original_owner_return(&wrong,11,&[7;5],&guard).is_err());
    assert_eq!(state.run(&request(2,READBACK,3),&guard).status,PASS);
    assert!(state.prepare_original_owner_return(&r,11,&[7;5],&guard).is_err());
    assert!(state.sys.owner_persisted.get().is_none());
    state.sys.owner_marker.set(true);
    let cold=state.run(&launch_request(RELEASE_SPACES),&guard);
    assert_eq!((cold.status,cold.flags&OWNED,cold.owned),(UNKNOWN,OWNED,1));
    assert!(state.sys.owner_marker.get()&&state.sys.minimize_writes.is_empty());
}


#[test]
fn host_loss_after_seal_before_dispatch_leaves_an_external_owner_hide_alone() {
    let (mut state, mut guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    guard.original_ticket = Some((22, 1));
    state.sys.windows.get_mut(&1).unwrap().3 = true;
    state.sys.owner_prepare_durable = true;
    let mut r = request(1, HIDE_MINIMIZED, 2);
    r.epoch = 1;
    r.timeout_ms = 3000;
    state.prepare_original_owner_return(&r, 22, &[7; 5], &guard).unwrap();
    state.seal_original_owner_return(&r, 22, &guard).unwrap();
    // The source app independently hid itself before the old worker issued
    // any hide. Even a complete otherwise-eligible hidden witness is not ours.
    guard.original_ticket = None;
    *state.sys.owner_return_reads.borrow_mut() = [3, 3, 1, 1].into();
    let release = state.run(&launch_request(RELEASE_SPACES), &guard);
    assert_eq!((release.status, release.owned), (PASS, 0));
    assert_eq!((state.sys.owner_hides.get(), state.sys.owner_unhides.get()), (0, 0));
    assert_eq!(state.sys.owner_return_reads.borrow().len(), 4);
    assert!(!state.owes_owner_visibility());
}

#[test]
fn release_only_uses_settled_new_input_for_the_already_observed_receiver() {
    for mode in 0..4 {
        let (mut state, mut guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        guard.original_ticket = Some((22, 1));
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        state.sys.owner_prepare_durable = true;
        let mut r = request(1, HIDE_MINIMIZED, 2);
        r.epoch = 1;
        r.timeout_ms = 3000;
        state.prepare_original_owner_return(&r, 22, &[7;5], &guard).unwrap();
        state.seal_original_owner_return(&r, 22, &guard).unwrap();
        let token = state.owner_return.as_ref().unwrap().token;
        state.sys.hide_original_owner(&token, &guard).unwrap();
        if mode != 1 {
            *state.sys.owner_return_reads.borrow_mut() = [3].into();
            assert!(matches!(state.sys.observe_owner_return(&token, OwnerReturnRead::Transaction),
                             Ok(OwnerReturnObservation::Hidden)));
        }
        state.sys.owner_current_hid.set(Some([8,7,7,7,7]));
        *state.sys.owner_return_reads.borrow_mut() = [3].into();
        assert!(state.sys.observe_owner_return(&token, OwnerReturnRead::Transaction).is_err());
        guard.original_ticket = None;
        if mode == 2 { state.sys.owner_input_before_write.set(Some([8,7,7,8,7])); }
        // 0 is an unconfirmed or changed receiver during the second physical read.
        *state.sys.owner_return_reads.borrow_mut() = [3,if mode == 3 {0} else {3},1,1].into();
        let out = state.run(&launch_request(RELEASE_SPACES), &guard);
        assert_eq!(out.status == PASS, mode == 0);
        assert_eq!(state.sys.owner_unhides.get(), u32::from(mode == 0));
        assert_eq!(state.owes_owner_visibility(), mode != 0);
        assert!(out.minimization_handoff.is_none() && state.sys.minimize_writes.is_empty());
    }
}

#[test]
fn release_can_observe_an_external_visibility_return_only_after_recording_the_original_hide() {
    let (mut state, mut guard) = setup();
    assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
    guard.original_ticket = Some((22, 1));
    state.sys.windows.get_mut(&1).unwrap().3 = true;
    state.sys.owner_prepare_durable = true;
    let mut r = request(1, HIDE_MINIMIZED, 2);
    r.epoch = 1;
    r.timeout_ms = 3000;
    state.prepare_original_owner_return(&r, 22, &[7; 5], &guard).unwrap();
    state.seal_original_owner_return(&r, 22, &guard).unwrap();
    let token = state.owner_return.as_ref().unwrap().token;
    state.sys.hide_original_owner(&token, &guard).unwrap();
    guard.original_ticket = None;
    let release = launch_request(RELEASE_SPACES);
    *state.sys.owner_return_reads.borrow_mut() = [6].into();
    assert_eq!(state.run(&release, &guard).status, UNKNOWN);
    *state.sys.owner_return_reads.borrow_mut() = [3, 6].into();
    assert!(matches!(state.sys.observe_owner_return(&token, OwnerReturnRead::Transaction),
                     Ok(OwnerReturnObservation::Hidden)));
    assert!(state.sys.observe_owner_return(&token, OwnerReturnRead::Transaction).is_err());
    for reads in [[6, 0], [6, 1], [6, 2], [6, 3], [3, 3]] {
        *state.sys.owner_return_reads.borrow_mut() = reads.into();
        assert_eq!(state.run(&release, &guard).status, UNKNOWN);
        assert!(state.owes_owner_visibility());
    }
    *state.sys.owner_return_reads.borrow_mut() = [6, 6].into();
    let done = state.run(&release, &guard);
    assert_eq!((done.status, done.owned), (PASS, 0));
    assert!(done.minimization_handoff.is_none() && !state.owes_owner_visibility());
    assert_eq!((state.sys.owner_hides.get(), state.sys.owner_unhides.get()), (1, 0));
    assert!(state.sys.minimize_writes.is_empty());
}

#[test]
fn host_loss_may_undo_one_hidden_original_only_and_keeps_the_debt_on_uncertain_delivery() {
    let (mut state,mut guard)=setup();
    guard.original_ticket=Some((22,1));
    assert_eq!(state.run(&request(1,TRIAL,1),&guard).status,PASS);
    state.sys.windows.get_mut(&1).unwrap().3=true;
    state.sys.owner_prepare_durable=true;
    let mut r=request(1,HIDE_MINIMIZED,2);r.epoch=1;r.timeout_ms=3000;
    state.prepare_original_owner_return(&r,22,&[7;5],&guard).unwrap();
    state.seal_original_owner_return(&r,22,&guard).unwrap();
    state.sys.hide_original_owner(&state.owner_return.as_ref().unwrap().token, &guard).unwrap();
    // The old Host ticket was revoked. A cleanup request can prove return,
    // but can never restart the original transaction or create another debt.
    guard.original_ticket=None;
    for (reads,unhides) in [(vec![3,0],0),(vec![3,3,0],1),(vec![3],1),(vec![1,0],1)] {
        *state.sys.owner_return_reads.borrow_mut()=reads.into();
        let result=state.run(&launch_request(RELEASE_SPACES),&guard);
        assert_eq!((result.status,result.owned,state.sys.owner_unhides.get()),(UNKNOWN,1,unhides));
        assert!(state.owes_owner_visibility());
    }
    *state.sys.owner_return_reads.borrow_mut()=[1,1].into();
    let released=state.run(&launch_request(RELEASE_SPACES),&guard);
    assert_eq!((released.status,released.owned,state.sys.owner_unhides.get()),(PASS,0,1));
    assert!(state.sys.minimize_writes.is_empty()&&!state.owes_owner_visibility());
}

#[test]
fn original_handoff_requires_the_measured_external_receiver_before_clearing_minimization() {
    for (reads, hid, hides, unhides, retired) in [
        (vec![4,3,3,3,1,1,1], [7;5], 1, 1, true),
        (vec![8,3,3,1,1,1], [7;5], 1, 1, true),
        // AXHidden and the native foreground receiver can settle on separate
        // observations of the same dispatched hide. Neither pending result
        // may repeat hide/unhide or clear minimization before the full return.
        (vec![8,8,8,3,3,1,1,1], [7;5], 1, 1, true),
        (vec![8,8,3,3,8,1,1,1], [7;5], 1, 1, true),
        (vec![3,3,8,1,1,1], [7;5], 1, 1, true),
        (vec![3,3,8,8,1,1,1], [7;5], 1, 1, true),
        (vec![3,3,7,1,1,1], [7;5], 1, 1, true),
        (vec![7,3,3,1,1,1], [7;5], 1, 0, false),
        (vec![3,7,1,1,1], [7;5], 1, 0, false),
        (vec![3,3,7,7,1,1,1], [7;5], 1, 1, false),
        (vec![3,3,7,3,1,1,1], [7;5], 1, 1, false),
        (vec![3,3,7,0,1,1,1], [7;5], 1, 1, false),
        (vec![3,3,7,1,0,1], [7;5], 1, 1, false),
        (vec![3,3,7,1,1,0], [7;5], 1, 1, false),
        (vec![4,0,3], [7;5], 1, 0, false),
        (vec![3,3,0,1], [7;5], 1, 1, false),
        (vec![3,3,1,1,0], [7;5], 1, 1, false),
        (vec![], [8;5], 0, 0, false),
    ] {
        let (mut state, mut guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        guard.original_ticket=Some((22,1));
        guard.origin_input=Some(hid);
        state.sys.owner_prepare_durable=true;
        state.sys.windows.get_mut(&1).unwrap().3=true;
        *state.sys.owner_return_reads.borrow_mut()=reads.into();
        let mut r=request(1,HIDE_MINIMIZED,2);
        r.epoch=1; r.timeout_ms=3000;
        let original_moves=state.sys.moved.len();
        let original_spaces=state.sys.next;
        let result=state.run(&r,&guard);
        assert_eq!(state.sys.owner_hides.get(),hides);
        assert_eq!(state.sys.owner_unhides.get(),unhides);
        assert_eq!(result.status==PASS,retired);
        assert_eq!(result.minimization_handoff.is_some(),retired);
        assert_eq!(state.sys.minimize_writes.len(),usize::from(retired));
        if retired {
            assert_eq!(result.minimization_handoff,Some(MinimizedHandoffEndpoint::finder_desktop(800,1200)));
            assert!(result.native_id!=10&&!state.owes_owner_visibility());
        } else {
            // Observing our own hide is only enough to undo it. A failed full
            // return/receiver proof still cannot create a slot or move a window.
            assert_eq!(state.sys.moved.len(),original_moves);
            assert_eq!(state.sys.next,original_spaces);
        }
    }
}

#[test]
fn pending_owner_visibility_cannot_outlive_its_deadline_or_a_changed_identity() {
    for (after_unhide, changed_identity) in [(false, false), (true, false), (false, true), (true, true)] {
        let (mut state, mut guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        guard.original_ticket = Some((22, 1));
        guard.origin_input = Some([7; 5]);
        state.sys.owner_prepare_durable = true;
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        let mut reads = if after_unhide { vec![3, 3] } else { vec![] };
        // 8 includes the original hide's unfinished AXHidden/foreground handoff,
        // as well as an unavailable or changing AX visibility read after our write.
        // A later invalid original/receiver remains 0 and cannot extend it.
        reads.extend(if changed_identity { vec![8, 0] } else { vec![8; 20] });
        *state.sys.owner_return_reads.borrow_mut() = reads.into();
        let mut r = request(1, HIDE_MINIMIZED, 2);
        r.epoch = 1;
        r.timeout_ms = 3000;
        let began = state.sys.now();
        let result = state.run(&r, &guard);
        assert_ne!(result.status, PASS);
        assert!(state.sys.now() - began <= Duration::from_millis(475));
        assert_eq!(state.sys.owner_hides.get(), 1);
        assert_eq!(state.sys.owner_unhides.get(), u32::from(after_unhide));
        assert!(state.owes_owner_visibility() && state.sys.minimize_writes.is_empty());
        // Returning the already issued hide is still possible, without resuming
        // the failed ticket or replaying either visibility write.
        guard.original_ticket = None;
        *state.sys.owner_return_reads.borrow_mut() = if after_unhide { vec![1, 1] } else { vec![3, 3, 1, 1] }.into();
        let released = state.run(&launch_request(RELEASE_SPACES), &guard);
        assert_eq!((released.status, released.owned), (PASS, 0));
        assert_eq!((state.sys.owner_hides.get(), state.sys.owner_unhides.get()), (1, 1));
        assert!(!state.owes_owner_visibility() && state.sys.minimize_writes.is_empty());
    }
}


#[test]
fn original_handoff_finder_reread_cannot_start_or_finish_outside_the_unhide_deadline() {
    // The post-unhide phase has its original 450 ms and waits 25 ms per observation.
    for (gap_cost, retry_cost, reads_left) in [(425, 0, 3), (400, 0, 3), (0, 400, 2)] {
        let (mut state, mut guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        guard.original_ticket = Some((22, 1));
        guard.origin_input = Some([7; 5]);
        state.sys.owner_prepare_durable = true;
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        *state.sys.owner_return_reads.borrow_mut() = [3, 3, 7, 1, 1, 1].into();
        *state.sys.owner_read_costs.borrow_mut() = [0, 0, gap_cost, retry_cost].map(Duration::from_millis).into();
        let mut r = request(1, HIDE_MINIMIZED, 2);
        r.epoch = 1;
        r.timeout_ms = 3000;
        let result = state.run(&r, &guard);
        assert_ne!(result.status, PASS);
        assert_eq!(state.sys.owner_return_reads.borrow().len(), reads_left);
        assert_eq!(state.sys.owner_hides.get(), 1);
        assert_eq!(state.sys.owner_unhides.get(), 1);
        assert!(state.owes_owner_visibility() && state.sys.minimize_writes.is_empty());
    }
}

#[test]
fn original_handoff_checks_the_natural_window_receiver_before_acquiring_a_parking_space() {
    // A visible window number alone cannot authorize the move or the clear.
    for (register, retained_ax, same_generation, passes) in [
        (true, 42, true, true), (false, 42, true, false),
        (true, 43, true, false), (true, 42, false, false),
    ] {
        let (mut state, mut guard) = setup();
        assert_eq!(state.run(&request(1, TRIAL, 1), &guard).status, PASS);
        let mut receiver = request(3, READBACK, 2);
        receiver.pid = 800;
        receiver.birth = 1200;
        if !same_generation { receiver.generation = [61; 16]; }
        state.sys.add(&receiver);
        if register { assert_eq!(state.run(&receiver, &guard).status, PASS); }
        state.sys.owner_window_receiver = Some((Lease::from(&receiver).unwrap().window, retained_ax));
        state.sys.owner_prepare_durable = true;
        guard.original_ticket = Some((22, 1));
        guard.origin_input = Some([7; 5]);
        state.sys.windows.get_mut(&1).unwrap().3 = true;
        *state.sys.owner_return_reads.borrow_mut() = [3, 3, 1, 1, 1].into();
        let mut r = request(1, HIDE_MINIMIZED, 3);
        r.epoch = 1;
        r.timeout_ms = 3000;
        let moves_before = state.sys.moved.len();
        let next_before = state.sys.next;
        let result = state.run(&r, &guard);
        assert_eq!(result.status == PASS, passes);
        assert_eq!(state.sys.minimize_writes.len(), usize::from(passes));
        assert!(!state.owes_owner_visibility());
        if passes {
            assert_eq!(result.minimization_handoff, Some(MinimizedHandoffEndpoint::window(800, 1200, 3)));
        } else {
            assert_eq!(state.sys.moved.len(), moves_before);
            assert_eq!(state.sys.next, next_before);
        }
    }
}

#[test]
fn held_owner_scope_requires_the_original_worker_lease_and_preserves_it_until_visibility_returns() {
    for mode in 0..9 {
        let (mut s,mut a)=setup();
        assert_eq!(s.run(&request(1,TRIAL,1),&a).status,PASS);
        let mut peer=request(2,HIDE,2);
        peer.group=[91;16];
        let old=s.run(&peer,&a);
        assert_eq!(old.status,PASS);
        s.sys.windows.get_mut(&1).unwrap().3=true;
        s.sys.owner_prepare_durable=true;
        let mut source=request(1,HIDE_MINIMIZED,3);
        source.epoch=1;source.timeout_ms=3000;
        let mut claimed=Request {operation:HIDE_MINIMIZED,epoch:source.epoch,timeout_ms:source.timeout_ms,
            intent:source.intent,native_id:old.native_id,..peer};
        match mode {
            2=>claimed.group=[99;16],3=>claimed.member=[99;16],4=>claimed.lifetime=[99;16],
            5=>claimed.native_id+=1,6=>claimed.frame.x+=2.,7=>claimed.generation=[99;16],
            8=>claimed.window+=1,_=>(),
        }
        a.original_ticket=Some((88,1));a.origin_input=Some([7;5]);
        a.origin_peer=(mode!=1).then_some(claimed);
        let prepared=s.prepare_original_owner_return(&source,88,&[7;5],&a);
        if mode!=0 {
            assert!(prepared.is_err(), "accepted unrelated peer, mode {mode}");
            assert!(!s.sys.owner_marker.get());
            continue;
        }
        prepared.unwrap();
        assert_eq!(s.sys.owner_peer.get(),Some((Lease::from(&peer).unwrap(),old.native_id)));
        s.seal_original_owner_return(&source,88,&a).unwrap();
        s.sys.hide_original_owner(&s.owner_return.as_ref().unwrap().token,&a).unwrap();
        let moves=s.sys.moved.len();
        *s.sys.owner_return_reads.borrow_mut()=[0].into();
        assert_ne!(s.run(&launch_request(RELEASE_SPACES),&a).status,PASS);
        assert_eq!(s.sys.moved.len(),moves);
        assert!(s.sys.owner_marker.get()&&s.owned.contains_key(&Lease::from(&peer).unwrap().window));
        *s.sys.owner_return_reads.borrow_mut()=[1,1].into();
        let release=s.run(&launch_request(RELEASE_SPACES),&a);
        assert_eq!((release.status,release.owned),(PASS,0));
        assert!(!s.sys.owner_marker.get());
        assert_eq!(s.sys.moved.last().map(|x|(x.1,x.2)),Some((2,10)));
    }
}
