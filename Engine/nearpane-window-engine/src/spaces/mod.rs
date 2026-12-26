//! Hidden classic Spaces owned by this process, with a behavior-qualified move route.
//! Extracted from Eugene Tiutiunnyk's stage-manager (MIT); see origins/spaces.json.
//! All live state is confined to the WM worker. Durable member and intent authority stays with Swift.
use crate::contract::*;
use std::collections::{BTreeMap, BTreeSet};
use std::time::{Duration, Instant};

#[cfg(target_os = "macos")]
mod installed;
mod launch;
mod read_timing;
mod system;
use read_timing::{AckShape, MoveConfirmationTiming, ReadTiming};
type Id = [u8; 16];
type Check<T> = Result<T, Fault>;
type Rows = BTreeSet<u64>;
const LIMIT: usize = 64;
const DEADLINE: Duration = Duration::from_millis(120);
// Bound waiting for placement and starting its first complete original-AX view,
// measured from the one issued move. Once a view succeeds, finish the two-read
// confirmation under the original request's authority: a slow positive native
// read is not an unknown window state. The only late reread is an already
// acknowledged hide whose first AX transport call consumed the short deadline.
// No path renews the request or sends another move.
const MOVE_CONFIRMATION_BUDGET: Duration = Duration::from_millis(650);
const AX_OBSERVATION_BUDGET: Duration = Duration::from_millis(650);
// A same-app native animation can keep the original AX object temporarily
// unresponsive. Only that transport result permits this total read-only budget;
// it is measured from the original tick, never extended after each failed read.
const AX_UNAVAILABLE_RECOVERY_BUDGET: Duration = Duration::from_millis(1000);
// An active AppKit deminiaturization includes the system animation, at most one
// original sibling focus return, and two complete post-action observations.
// This fixed upper bound never restarts; the original ticket can expire sooner.
const MINIMIZE_COMPLETION_BUDGET: Duration = Duration::from_millis(2000);

// Stable values for the bounded ABI receipt; no window title or private data.
#[repr(u32)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Why {
    Ready = 200,
    Disabled,
    Build,
    Symbols,
    Connection,
    Topology,
    Identity,
    Membership,
    Scope,
    MinimizedOrAX,
    Unowned,
    Conflict,
    Capacity,
    NoDelivery,
    Uncertain,
    NotEmpty,
    Stale,
    Readback,
    RestoreFirst,
    TrialOwnWindow,
    TrialPassed,
    ClassicRoute,
    BridgeRoute,
    ShowVerified,
    HideVerified,
    Cleanup,
    Health,
    LaunchPassed,
    ProbeClosed,
    ProbeFocus,
    AXCannotComplete,
    MinimizedFocus,
    // Reserved receipt code: list bystanders no longer define retained identity.
    #[allow(dead_code)]
    ListedWindowNumberUnavailable,
}
#[derive(Clone, Copy, Debug)]
struct Fault(u32, Why);
fn unknown(why: Why) -> Fault {
    Fault(UNKNOWN, why)
}
fn fail(why: Why) -> Fault {
    Fault(FAIL, why)
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Ord, PartialOrd)]
struct Window {
    number: u32,
    pid: i32,
    birth: u64,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Ord, PartialOrd)]
struct Home {
    display: Id,
    uuid: Id,
    id: u64,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Ord, PartialOrd)]
struct Slot {
    home: Home,
    group: Id,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
struct Lease {
    window: Window,
    slot: Slot,
    member: Id,
    lifetime: Id,
    generation: Id,
}
fn trace_fault(phase: &str, lease: Lease, parking: u64, Fault(status, why): Fault) {
    if std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_none() { return; }
    eprintln!("{{\"event\":\"spacesLeaseFault\",\"phase\":\"{phase}\",\"status\":{status},\"detail\":{},\"pid\":{},\"birth\":{},\"window\":{},\"home\":{},\"parking\":{parking}}}",
        why as u32, lease.window.pid, lease.window.birth, lease.window.number, lease.slot.home.id);
}
fn trace_geometry(phase: &str, lease: Lease, expected: Seen, observed: Seen) {
    if std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_none() { return; }
    eprintln!("{{\"event\":\"spacesWindowGeometry\",\"phase\":\"{phase}\",\"window\":{},\"expectedRect\":{:?},\"observedRect\":{:?},\"expectedVisible\":{},\"observedVisible\":{}}}",
        lease.window.number,expected.rect,observed.rect,expected.visible,observed.visible);
}
impl Lease {
    fn from(r: &Request) -> Check<Self> {
        let valid = r.window > 0
            && r.pid > 1
            && r.birth > 0
            && r.native_id > 0
            && [
                r.intent,
                r.group,
                r.display,
                r.native_space,
                r.member,
                r.lifetime,
                r.generation,
            ]
            .iter()
            .all(|id| *id != [0; 16]);
        if !valid {
            return Err(fail(Why::Identity));
        }
        Ok(Self {
            window: Window {
                number: r.window,
                pid: r.pid,
                birth: r.birth,
            },
            slot: Slot {
                home: Home {
                    display: r.display,
                    uuid: r.native_space,
                    id: r.native_id,
                },
                group: r.group,
            },
            member: r.member,
            lifetime: r.lifetime,
            generation: r.generation,
        })
    }
}
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Ord, PartialOrd)]
struct Desktop {
    display: Id,
    uuid: Id,
    id: u64,
    kind: i32,
    current: u32,
}
#[derive(Clone, Copy)]
enum WindowScope<'a> {
    Transaction(&'a [Desktop]),
    OriginalHome { parking: u64 },
}
impl WindowScope<'_> {
    fn returning(self) -> bool { matches!(self, Self::OriginalHome { .. }) }
}
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
#[repr(u32)]
enum Route {
    Classic = 1,
    Bridge = 2,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum Delivery {
    Refused,
    Accepted,
    Uncertain,
}
#[derive(Clone, Copy, Debug)]
struct Seen {
    visible: bool,
    rect: [f64; 4],
}

#[repr(C)]
#[derive(Clone, Copy)]
struct SiblingScope {
    connection: i32, pid: i32,
    birth: u64, home: u64, hidden: u64,
    target: u32, receiver: u32,
    target_rect: [f64; 4], receiver_rect: [f64; 4],
    hid: [u32; 5],
}
#[derive(Clone, Copy, PartialEq, Eq)]
enum SiblingFocus { Receiver, MinimizedOriginal }

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(i32)]
enum OwnerReturnObservation { Visible = 1, Exited = 2, Hidden = 3, OriginalStillFront = 4, HideNotSent = 5, ExternallyReturned = 6, RetainedFinderFrontmostGap = 7, VisibilityPending = 8 }
#[derive(Clone, Copy, PartialEq, Eq)]
enum OwnerReturnRead { Transaction, Release }
impl OwnerReturnObservation {
    fn from_read(value: i32) -> Check<Self> {
        match value {
            1 => Ok(Self::Visible), 2 => Ok(Self::Exited), 3 => Ok(Self::Hidden), 4 => Ok(Self::OriginalStillFront),
            5 => Ok(Self::HideNotSent), 6 => Ok(Self::ExternallyReturned), 7 => Ok(Self::RetainedFinderFrontmostGap),
            8 => Ok(Self::VisibilityPending),
            _ => Err(unknown(Why::RestoreFirst)),
        }
    }
}
struct OwnerReturnPeer<'a,W> {
    lease: Lease,
    parking: u64,
    frame: [f64;4],
    witness: &'a W,
}
trait Platform {
    type Witness: Clone;
    type MinimizedFocus;
    type OwnerReturn;
    fn owner_return_marker(&self) -> bool { false }
    fn prepare_owner_return(&self, _request: &Request, _ticket: u64, _c: i32, _original: &Self::Witness,
                            _hid: &[u32; 5], _peer: Option<OwnerReturnPeer<Self::Witness>>) -> Check<(Self::OwnerReturn,bool)> { Err(unknown(Why::RestoreFirst)) }
    fn seal_owner_return(&self, _token: &Self::OwnerReturn) -> Check<()> { Err(unknown(Why::RestoreFirst)) }
    fn hide_original_owner<A: Authority>(&self, _token: &Self::OwnerReturn, _a: &A) -> Check<()> { Err(unknown(Why::MinimizedFocus)) }
    fn returned_owner_focus(&self, _token: &Self::OwnerReturn) -> Check<(Self::MinimizedFocus, MinimizedHandoffEndpoint)> {
        Err(unknown(Why::MinimizedFocus))
    }
    fn confirm_original_receiver(&self, _focus: &Self::MinimizedFocus, _window: Window, _witness: &Self::Witness) -> Check<()> {
        Err(unknown(Why::MinimizedFocus))
    }
    fn abort_unsent_owner_return(&self, _token: &Self::OwnerReturn) -> Check<()> { Err(unknown(Why::RestoreFirst)) }
    fn observe_owner_return(&self, _token: &Self::OwnerReturn, _purpose: OwnerReturnRead) -> Check<OwnerReturnObservation> { Err(unknown(Why::RestoreFirst)) }
    fn unhide_original_owner<A: Authority>(&self, _token: &Self::OwnerReturn, _purpose: OwnerReturnRead, _a: &A) -> Check<()> { Err(unknown(Why::RestoreFirst)) }
    fn complete_owner_return(&self, _token: &Self::OwnerReturn, _observed: OwnerReturnObservation) -> Check<()> { Err(unknown(Why::RestoreFirst)) }
    fn flags(&self) -> u32;
    fn now(&self) -> Instant {
        Instant::now()
    }
    fn wait(&self, duration: Duration) {
        std::thread::sleep(duration);
    }
    fn target(&self) -> bool;
    fn connection(&self) -> Check<i32>;
    fn desktops(&self, c: i32) -> Check<Vec<Desktop>>;
    /// Returning an existing lease needs its original home, not a stable current Desktop.
    fn return_desktops(&self, c: i32) -> Check<Vec<Desktop>> { self.desktops(c) }
    /// The sorted full inventory retains the multiplicity of managed full-screen Spaces.
    fn all(&self, c: i32) -> Check<Vec<u64>>;
    fn return_inventory(&self, c: i32) -> Check<Vec<u64>> { self.all(c) }
    fn members(&self, c: i32, space: u64) -> Check<Rows>;
    fn spaces(&self, c: i32, number: u32) -> Check<Rows>;
    /// Optional diagnostic query; no numeric private type grants write authority.
    fn space_type(&self, _c: i32, _space: u64) -> Option<i32> { None }
    fn surface(&self, window: Window) -> Check<Seen>;
    fn bind(&self, window: Window) -> Check<Self::Witness>;
    fn adopt_minimized(&self, _window: Window, _original: &Self::Witness) -> Check<Self::Witness> { Err(unknown(Why::MinimizedOrAX)) }
    fn see(&self, w: Window, witness: &Self::Witness) -> Check<Seen>;
    fn see_minimized(&self, _c: i32, window: Window, witness: &Self::Witness,
                     _target: u64, _other: u64) -> Check<Seen> { self.see(window, witness) }
    fn minimized(&self, _w: &Self::Witness) -> Check<bool> { Ok(false) }
    fn minimized_focus(&self, _w: Window) -> Check<Self::MinimizedFocus> { Err(unknown(Why::MinimizedFocus)) }
    fn confirm_minimized_focus(&self, _w: Window, _focus: &Self::MinimizedFocus) -> Check<()> { Err(unknown(Why::MinimizedFocus)) }
    fn physical_input(&self) -> Check<[u32; 5]> { Err(unknown(Why::MinimizedFocus)) }
    fn sibling_focus(&self, _focus: &Self::MinimizedFocus, _target: &Self::Witness,
                     _sibling: &Self::Witness, _scope: &SiblingScope) -> Check<SiblingFocus> {
        Err(unknown(Why::MinimizedFocus))
    }
    fn return_sibling_focus<F: Fn() -> bool>(&self, _focus: &Self::MinimizedFocus, _target: &Self::Witness,
                            _sibling: &Self::Witness, _scope: &SiblingScope, _allowed: &F) -> Delivery {
        Delivery::Refused
    }
    fn clear_minimized<A: Authority>(&mut self, _w: Window, _witness: &Self::Witness, _focus: &Self::MinimizedFocus, _a: &A) -> Delivery { Delivery::Refused }
    // This is an unverified candidate for the next normal visible READBACK.
    // The strict document view must succeed before it can replace a lease witness.
    fn restored_document_frame(&self, _w: &Self::Witness) -> Check<[f64; 4]> { Err(unknown(Why::Identity)) }
    fn restored_document_candidate(&self, _w: &Self::Witness) -> Option<Self::Witness> { None }
    fn transparent_canary(&self, _w: &Self::Witness) -> bool {
        false
    }
    fn enrolled_transparent_fixture(&self, _window: Window) -> bool {
        false
    }
    fn canary(&mut self, _op: launch::PanelOp, _a: &impl Authority) -> Check<launch::Panel> {
        Err(Fault(UNSUPPORTED, Why::Disabled))
    }
    fn absent(&self, _number: u32) -> Check<bool> {
        Err(unknown(Why::Readback))
    }
    /// True only when the exact process/window lifetime has ended. A failed query is unknown.
    fn departed(&self, window: Window) -> Check<bool> { self.absent(window.number) }
    fn create(&mut self, c: i32) -> Check<u64>;
    fn destroy(&mut self, c: i32, space: u64) -> Delivery;
    fn move_window(&mut self, c: i32, route: Route, w: Window, target: u64, mask: u32) -> Delivery;
}
trait Authority {
    fn original_held_peer(&self) -> Option<Request> { None }
    fn minimized_origin_input(&self) -> Option<[u32;5]> { None }
    fn original_ticket(&self) -> Option<(u64,u64)> { None }
    fn active(&self) -> Check<()>;
    fn observation(&self) -> Check<()>;
    fn fixture_parked_input(&self, _parking: u64) -> Check<()> {
        Ok(())
    }
    fn fixture_companions(&self, _home: u64, _hidden: bool) -> Check<()> {
        Ok(())
    }
    fn fixture_home_ax(&self) -> Check<()> {
        Ok(())
    }
    fn fixture_journal_start(
        &self,
        _top: &[Desktop],
        _inventory: &[u64],
        _home: u64,
        _frame: Option<&[f64; 4]>,
        _members: usize,
    ) -> Check<()> {
        Ok(())
    }
    fn fixture_membership_receipt(&self, _window: Window, _space: u64, _hidden: bool) -> Check<()> {
        Ok(())
    }
    fn fixture_recovered(&self, _external: bool, _window: u32, _space: u64) -> Check<()> {
        Ok(())
    }
    fn approved_route(&self) -> Option<Route> {
        None
    }
    fn retained(&self) -> Option<PanelPermit> {
        None
    }
}
// Issued only for an already authorized callback that opens/closes a Host-owned
// panel. The installed fixture permit never becomes a generic engine Control.
enum PanelPermit {
    Runtime(Control),
    #[cfg(target_os = "macos")]
    Fixture(installed::Guard),
}
impl PanelPermit {
    fn allowed(&self) -> bool {
        match self {
            Self::Runtime(control) => control.may_write(),
            #[cfg(target_os = "macos")]
            Self::Fixture(guard) => guard.active().is_ok(),
        }
    }
}
impl Authority for Control {
    fn original_held_peer(&self) -> Option<Request> { self.original_held_peer }
    fn minimized_origin_input(&self) -> Option<[u32;5]> { self.minimized_origin_input }
    fn original_ticket(&self) -> Option<(u64,u64)> { Some((self.ticket,self.expected)) }
    fn approved_route(&self) -> Option<Route> {
        match self.approved_spaces_route()? {
            1 => Some(Route::Classic),
            2 => Some(Route::Bridge),
            _ => None,
        }
    }
    fn retained(&self) -> Option<PanelPermit> {
        Some(PanelPermit::Runtime(self.clone()))
    }
    fn active(&self) -> Check<()> {
        self.observation()?;
        if self.may_write() {
            Ok(())
        } else {
            Err(Fault(UNSUPPORTED, Why::Disabled))
        }
    }
    fn observation(&self) -> Check<()> {
        self.guard().map_err(|s| Fault(s, Why::Stale))
    }
}

struct Passive {
    until: Instant,
    // Only this private read budget may defer health. A native Readback fault
    // with the same detail is still a fault, not evidence of budget exhaustion.
    exhausted: std::cell::Cell<bool>,
}
impl Passive {
    fn observation_at(&self, now: Instant) -> Check<()> {
        if now < self.until {
            Ok(())
        } else {
            self.exhausted.set(true);
            Err(Fault(TIMEOUT, Why::Readback))
        }
    }
}
impl Authority for Passive {
    fn active(&self) -> Check<()> {
        Err(Fault(UNSUPPORTED, Why::Disabled))
    }
    fn observation(&self) -> Check<()> {
        self.observation_at(Instant::now())
    }
}

struct Bound<W> {
    lease: Lease,
    witness: W,
    original: [f64; 4],
    pending_target: std::cell::Cell<Option<u64>>,
}
struct ShownDocument<W> {
    candidate: W,
    original_frame: [f64; 4],
    original_parking: u64,
}
struct Remembered<W> {
    lease: Lease,
    witness: W,
    shown: Option<ShownDocument<W>>,
}
struct Space {
    id: u64,
    destroy_issued: bool,
    owner: Lease,
}
struct OriginalOwnerReturn<T> {
    token: T,
    lease: Lease,
    intent: Id,
    epoch: u64,
    ticket: u64,
    hid: [u32; 5],
    durable: bool,
    may_have_dispatched: bool,
    unhide_sent: bool,
}
struct State<P: Platform> {
    sys: P,
    connection: Option<i32>,
    owner_return: Option<OriginalOwnerReturn<P::OwnerReturn>>,
    route: Option<Route>,
    owned: BTreeMap<Window, Bound<P::Witness>>,
    // Read-only original AX identities for visible standard windows. These are
    // not hidden leases and do not claim ownership or block an empty shutdown.
    visible: BTreeMap<Window, Remembered<P::Witness>>,
    slots: BTreeMap<Slot, Space>,
    seen_intents: BTreeSet<Id>,
    failed: bool,
    // A passive observation was incomplete without contrary evidence. No health or normal
    // write is granted until command_health completes the full current proof.
    pending_health: bool,
    next_tick: Option<Instant>,
    launch: Option<launch::CanaryRun>,
    tick_cursor: usize,
}
impl<P: Platform> State<P> {
    fn new(sys: P) -> Self {
        Self {
            sys,
            connection: None,
            owner_return: None,
            route: None,
            owned: BTreeMap::new(),
            visible: BTreeMap::new(),
            slots: BTreeMap::new(),
            seen_intents: BTreeSet::new(),
            failed: false,
            pending_health: false,
            next_tick: None,
            launch: None,
            tick_cursor: 0,
        }
    }
    fn remembered(&self, lease: Lease) -> Option<P::Witness> {
        self.visible.get(&lease.window).filter(|saved|
            saved.lease.lifetime == lease.lifetime && saved.lease.generation == lease.generation &&
            saved.lease.slot.home == lease.slot.home
        ).map(|saved| saved.witness.clone())
    }
    fn connect(&mut self) -> Check<i32> {
        if !self.sys.target() {
            return Err(Fault(UNSUPPORTED, Why::Build));
        }
        if self.sys.flags() & 1 == 0 {
            return Err(Fault(UNSUPPORTED, Why::Symbols));
        }
        let c = self.sys.connection()?;
        if self.connection.is_some_and(|old| old != c) {
            self.failed = true;
            return Err(unknown(Why::Connection));
        }
        self.connection = Some(c);
        Ok(c)
    }
    fn topology(&self, c: i32, home: Home) -> Check<Vec<Desktop>> {
        self.read_topology(c, home, false)
    }
    fn read_topology(&self, c: i32, home: Home, returning: bool) -> Check<Vec<Desktop>> {
        if self.sys.connection()? != c {
            return Err(unknown(Why::Connection));
        }
        let mut list = if returning { self.sys.return_desktops(c)? } else { self.sys.desktops(c)? };
        let mut ids = Rows::new();
        let mut scopes = BTreeSet::new();
        let mut current = BTreeMap::new();
        for d in &list {
            if d.id == 0
                || d.display == [0; 16]
                || !ids.insert(d.id)
                // An uninitialized Desktop can become current through normal
                // system navigation. Observe it exactly without allowing it to
                // become the retained home of any managed window transaction.
                || (d.uuid == [0; 16] && d.display == home.display && d.id == home.id)
                || (d.uuid != [0; 16] && !scopes.insert((d.display, d.uuid)))
            {
                return Err(unknown(Why::Topology));
            }
            *current.entry(d.display).or_insert(0u32) += d.current;
        }
        if (!returning && !current.values().all(|v| *v == 1))
            || !list.iter().any(|d| {
                d.display == home.display
                    && d.id == home.id
                    && d.uuid == home.uuid
                    && d.kind == 0
            })
        {
            return Err(unknown(Why::Scope));
        }
        // Display enumeration can vary. The order of Spaces within each physical
        // display is user-visible in Mission Control and must survive a transaction.
        list.sort_by_key(|desktop| desktop.display);
        Ok(list)
    }
    fn scope(&self, c: i32, home: Home, top: &[Desktop], a: &impl Authority) -> Check<()> {
        self.window_scope(c, home, WindowScope::Transaction(top), a)
    }
    fn window_scope(&self, c: i32, home: Home, scope: WindowScope<'_>, a: &impl Authority) -> Check<()> {
        a.observation()?;
        match scope {
            WindowScope::Transaction(top) => {
                if self.topology(c, home)? != top { return Err(unknown(Why::Topology)); }
            }
            WindowScope::OriginalHome { parking } => {
                // Native full-screen entry can change the current Space and its
                // roster while this retained receiver is returning home. Only
                // the original home and our still-private parking slot matter.
                let current = self.read_topology(c, home, true)?;
                if parking == 0 || current.iter().any(|d| d.id == parking) {
                    return Err(unknown(Why::Conflict));
                }
            }
        }
        Ok(())
    }
    fn scope_inventory(&self, c: i32, scope: WindowScope<'_>) -> Check<Vec<u64>> {
        if scope.returning() { self.sys.return_inventory(c) } else { self.sys.all(c) }
    }
    fn occupants(&self, c: i32, slot: Slot, sid: u64) -> Check<Rows> {
        let set = self.sys.members(c, sid)?;
        if set.iter().any(|id| {
            !self
                .owned
                .values()
                .any(|w| w.lease.slot == slot && u64::from(w.lease.window.number) == *id)
        }) {
            return Err(unknown(Why::NotEmpty));
        }
        Ok(set)
    }
    fn get_slot(
        &mut self,
        c: i32,
        lease: Lease,
        witness: &P::Witness,
        top: &[Desktop],
        a: &impl Authority,
        from_minimized: bool,
    ) -> Check<u64> {
        let slot = lease.slot;
        if let Some(s) = self.slots.get(&slot) {
            let id = s.id;
            if s.destroy_issued || !self.sys.all(c)?.contains(&id) || top.iter().any(|d| d.id == id)
            {
                return Err(unknown(Why::Conflict));
            }
            self.occupants(c, slot, id)?;
            return Ok(id);
        }
        if self.slots.len() >= LIMIT {
            return Err(fail(Why::Capacity));
        }
        let before = self.sys.all(c)?;
        self.scope(c, slot.home, top, a)?;
        if from_minimized { self.minimized_view(c, lease, witness, 0)?; }
        else { self.view(c, lease, witness, 0, false, None)?; }
        a.active()?;
        let sid = self.sys.create(c).inspect_err(|_| self.failed = true)?;
        // Never claim or destroy a pre-existing ID, even when creation returned it.
        if sid == 0 || before.contains(&sid) || top.iter().any(|d| d.id == sid) {
            self.failed = true;
            return Err(unknown(Why::Conflict));
        }
        self.slots.insert(
            slot,
            Space {
                id: sid,
                destroy_issued: false,
                owner: lease,
            },
        );
        // The native call returned this new, previously absent ID. Other apps
        // may create private Spaces concurrently; they do not grant us ownership.
        if !self.sys.all(c)?.contains(&sid) || !self.sys.members(c, sid)?.is_empty() {
            return Err(unknown(Why::Conflict));
        }
        self.scope(c, slot.home, top, a)?;
        Ok(sid)
    }
    fn cleanup(&mut self, c: i32, slot: Slot, scope: WindowScope<'_>, a: &impl Authority) -> Check<()> {
        self.cleanup_until(c, slot, scope, a, None)
    }
    // Only the launch probe may share its close confirmation deadline.
    // Normal Space changes retain the original acknowledgement budget.
    fn cleanup_until(&mut self, c: i32, slot: Slot, scope: WindowScope<'_>, a: &impl Authority,
                     close_end: Option<Instant>) -> Check<()> {
        let Some(s) = self.slots.get(&slot) else {
            return Ok(());
        };
        let sid = s.id;
        if self.owned.values().any(|w| w.lease.slot == slot) {
            return Ok(());
        }
        self.window_scope(c, slot.home, scope, a)?;
        if matches!(scope, WindowScope::Transaction(top) if top.iter().any(|d| d.id == sid)) ||
           matches!(scope, WindowScope::OriginalHome { parking } if parking != sid) {
            return Err(unknown(Why::Conflict));
        }
        let before = self.scope_inventory(c, scope)?;
        if !before.contains(&sid) {
            if s.destroy_issued {
                self.slots.remove(&slot);
                return Ok(());
            }
            return Err(unknown(Why::Connection));
        }
        if s.destroy_issued {
            return Err(unknown(Why::Uncertain));
        }
        if !self.sys.members(c, sid)?.is_empty() {
            return Err(unknown(Why::NotEmpty));
        }
        self.window_scope(c, slot.home, scope, a)?;
        if !self.sys.members(c, sid)?.is_empty() {
            return Err(unknown(Why::NotEmpty));
        }
        if close_end.is_some_and(|end| self.sys.now() >= end) {
            return Err(unknown(Why::Cleanup));
        }
        a.active()?;
        self.slots.get_mut(&slot).unwrap().destroy_issued = true;
        if self.sys.destroy(c, sid) == Delivery::Refused {
            self.slots.get_mut(&slot).unwrap().destroy_issued = false;
            return Err(fail(Why::NoDelivery));
        }
        let until = close_end.unwrap_or_else(|| self.sys.now() + DEADLINE);
        loop {
            self.window_scope(c, slot.home, scope, a)?;
            if !self.scope_inventory(c, scope)?.contains(&sid) {
                self.slots.remove(&slot);
                return Ok(());
            }
            if self.sys.now() >= until {
                return Err(unknown(Why::Cleanup));
            }
            self.sys.wait(Duration::from_millis(4));
        }
    }
    fn view(&self, c: i32, lease: Lease, w: &P::Witness, sid: u64, hidden: bool,
            overview_frame: Option<[f64; 4]>) -> Check<Seen> {
        self.window_view(c, lease, w, sid, hidden, overview_frame, false)
    }
    fn window_view(&self, c: i32, lease: Lease, w: &P::Witness, sid: u64, hidden: bool,
                   overview_frame: Option<[f64; 4]>, returning: bool) -> Check<Seen> {
        let window = lease.window;
        let mut timing = ReadTiming::new("view", window, "minimized");
        if self.sys.minimized(w).inspect_err(|&fault| trace_fault("view-minimized-read", lease, sid, fault))? {
            let fault = unknown(Why::MinimizedOrAX);
            trace_fault("view-confirmed-minimized", lease, sid, fault);
            return Err(fault);
        }
        let target = if hidden { sid } else { lease.slot.home.id };
        timing.stage("first-see");
        let a = self.sys.see(window, w)?;
        timing.stage("forward-and-target-membership");
        let membership = self.sys.spaces(c, window.number)?;
        if membership != Rows::from([target])
            || !self
                .sys
                .members(c, target)?
                .contains(&u64::from(window.number))
        {
            return Err(unknown(Why::Membership));
        }
        timing.stage("other-membership");
        let other = if hidden { lease.slot.home.id } else { sid };
        if other != 0
            && self
                .sys
                .members(c, other)?
                .contains(&u64::from(window.number))
        {
            return Err(unknown(Why::Membership));
        }
        timing.stage("second-see");
        let b = self.sys.see(window, w)?;
        if let Some(expected) = overview_frame {
            timing.stage("original-ax-layout");
            // OP13 returns real windows to macOS while its overview controls
            // their CG presentation. App Expose can keep another app offscreen;
            // membership and the original AX layout still prove its return.
            if hidden || self.sys.restored_document_frame(w)? != expected {
                return Err(unknown(Why::Identity));
            }
        } else {
            timing.stage("managed-desktops");
            // A native system transition may keep the original home offscreen.
            // The return reader marks current only with positive native proof;
            // an unsettled current header does not invalidate the original home.
            let desktops = if returning { self.sys.return_desktops(c)? } else { self.sys.desktops(c)? };
            let home_visible = desktops.iter().any(|d| {
                d.display == lease.slot.home.display && d.id == lease.slot.home.id && d.current == 1
            });
            timing.stage("geometry-and-visibility");
            if a.rect != b.rect
                || a.visible != b.visible
                || (!self.sys.transparent_canary(w)
                    && b.visible == hidden
                    && (hidden || (home_visible && !self.sys.enrolled_transparent_fixture(window))))
            {
                return Err(unknown(Why::Readback));
            }
        }
        timing.completed();
        Ok(b)
    }
    fn minimized_view(&self, c: i32, lease: Lease, w: &P::Witness, sid: u64) -> Check<Seen> {
        let target = if sid == 0 { lease.slot.home.id } else { sid };
        let other = if sid == 0 { 0 } else { lease.slot.home.id };
        let seen = self.sys.see_minimized(c, lease.window, w, target, other)?;
        if seen.visible {
            let fault = unknown(Why::MinimizedOrAX);
            trace_fault("minimized-still-onscreen", lease, sid, fault);
            return Err(fault);
        }
        if !self.sys.minimized(w).inspect_err(|&fault| trace_fault("minimized-state-read", lease, sid, fault))? {
            let fault = unknown(Why::MinimizedOrAX);
            trace_fault("minimized-confirmed-false", lease, sid, fault);
            return Err(fault);
        }
        let membership = self.sys.spaces(c, lease.window.number)?;
        let valid = if sid == 0 {
            membership.is_empty() || membership == Rows::from([lease.slot.home.id])
        } else { membership == Rows::from([sid]) };
        if !valid || (sid != 0 && !self.sys.members(c, sid)?.contains(&u64::from(lease.window.number))) {
            return Err(unknown(Why::Membership));
        }
        Ok(seen)
    }
    fn moved(
        &mut self,
        c: i32,
        lease: Lease,
        sid: u64,
        hidden: bool,
        route: Route,
        scope: WindowScope<'_>,
        a: &impl Authority,
        overview_return: bool,
    ) -> Check<Seen> {
        let bound = self.owned.get(&lease.window).ok_or(fail(Why::Unowned))?;
        if bound.lease != lease {
            return Err(fail(Why::Identity));
        }
        self.occupants(c, lease.slot, sid)?;
        let original = self.window_view(c, lease, &bound.witness, sid, !hidden, None, scope.returning())?;
        // Only OP13 may interpret a signed system overview presentation. The
        // retained original AX receiver must still expose its unchanged logical
        // layout; a CG thumbnail is never adopted as the window's new layout.
        let overview_frame = if overview_return {
            if hidden { return Err(fail(Why::Identity)); }
            let frame = self.sys.restored_document_frame(&bound.witness)?;
            if frame != bound.original { return Err(unknown(Why::Identity)); }
            Some(frame)
        } else { None };
        if hidden && original.rect != bound.original {
            trace_geometry("before-hide", lease, Seen { rect: bound.original, ..original }, original);
            return Err(unknown(Why::Identity));
        }
        self.window_scope(c, lease.slot.home, scope, a)?;
        let latest = self.sys.see(lease.window, &bound.witness)?;
        if latest.visible != original.visible || latest.rect != original.rect {
            trace_geometry("before-move", lease, original, latest);
            return Err(unknown(Why::Identity));
        }
        if self.sys.spaces(c, lease.window.number)?
            != Rows::from([if hidden { lease.slot.home.id } else { sid }])
        {
            return Err(unknown(Why::Membership));
        }
        a.active()?;
        let target = if hidden { sid } else { lease.slot.home.id };
        let mask = if hidden { 7 } else { 15 };
        if bound.pending_target.get() == Some(target) {
            return Err(unknown(Why::Uncertain));
        }
        bound.pending_target.set(Some(target));
        if self.sys.move_window(c, route, lease.window, target, mask) == Delivery::Refused {
            bound.pending_target.set(None);
            return Err(fail(Why::NoDelivery));
        }
        // Preserve the original anchor immediately after move_window returns;
        // preflight and the native write itself remain under the same request.
        let started = self.sys.now();
        let until = started + DEADLINE;
        let confirmation_until = started + MOVE_CONFIRMATION_BUDGET;
        let mut timing = MoveConfirmationTiming::new(lease.window, target, started,
            MOVE_CONFIRMATION_BUDGET, MOVE_CONFIRMATION_BUDGET);
        let other = if hidden { lease.slot.home.id } else { sid };
        let number = u64::from(lease.window.number);
        let clock = || self.sys.now();
        let observe_scope = || { self.window_scope(c, lease.slot.home, scope, a)?; a.observation() };
        let occupant_shape = |rows: &Rows| AckShape::Reverse { count: rows.len(), window_present: rows.contains(&number) };
        // This acknowledgement is only Space placement, never an AX identity or
        // geometry proof. Reobserve after a delayed wake within the same total
        // budget; both complete original-window views are still required below.
        loop {
            timing.begin_ack_attempt();
            timing.ack_read("opening-scope", clock, observe_scope, |_| AckShape::Scope)?;
            if self.sys.now() >= confirmation_until {
                self.failed = true;
                return Err(Fault(TIMEOUT, Why::Uncertain));
            }
            let membership = (|| {
                let forward = timing.ack_read("window-spaces", clock,
                    || self.sys.spaces(c, lease.window.number), |rows| AckShape::Forward {
                        count: rows.len(), target_present: rows.contains(&target), source_present: rows.contains(&other),
                    })?;
                if forward != Rows::from([target]) {
                    return Err(unknown(Why::Membership));
                }
                let target_members = timing.ack_read("target-members", clock, || self.sys.members(c, target), occupant_shape)?;
                if !target_members.contains(&number) {
                    return Err(unknown(Why::Membership));
                }
                if other != 0 && timing.ack_read("source-members", clock,
                    || self.sys.members(c, other), occupant_shape)?.contains(&number) {
                    return Err(unknown(Why::Membership));
                }
                Ok(())
            })();
            match membership {
                Ok(()) => {
                    timing.ack_read("closing-scope", clock, observe_scope, |_| AckShape::Scope)?;
                    let now = self.sys.now();
                    if now >= confirmation_until {
                        self.failed = true;
                        return Err(Fault(TIMEOUT, Why::Uncertain));
                    }
                    timing.acknowledged(now);
                    break;
                }
                Err(Fault(_, Why::Membership | Why::Readback | Why::AXCannotComplete)) => {}
                Err(e) => {
                    self.failed = true;
                    return Err(e);
                }
            }
            if self.sys.now() >= confirmation_until {
                self.failed = true;
                return Err(Fault(TIMEOUT, Why::Uncertain));
            }
            timing.wait_before_retry(clock, || self.sys.wait(Duration::from_millis(4)));
            if self.sys.now() >= confirmation_until {
                // A late wake never starts a new budget or authorizes a read
                // after the original move's placement observation deadline.
                a.observation()?;
                self.failed = true;
                return Err(Fault(TIMEOUT, Why::Uncertain));
            }
        }
        let mut hit = 0;
        let mut retrying_miss = false;
        let mut late_ax_pair = false;
        let confirmed = loop {
            self.window_scope(c, lease.slot.home, scope, a)?;
            a.observation()?;
            // Before the first positive view, an unconfirmed placement still
            // has its original observation window. A successful first view
            // grants only the next independent read, never a write or a new
            // request deadline. Scope and original authority bracket both.
            let before_view = self.sys.now();
            let observation_expired = if late_ax_pair {
                before_view >= confirmation_until
            } else if retrying_miss {
                before_view >= until
            } else {
                hit == 0 && before_view >= confirmation_until
            };
            if observation_expired {
                self.failed = true;
                return Err(Fault(TIMEOUT, Why::Uncertain));
            }
            timing.begin_full_view();
            let observation = self.window_view(c, lease, &bound.witness, sid, hidden, overview_frame, scope.returning());
            match observation {
                Ok(seen) if overview_frame.is_some() || seen.rect == original.rect => {
                    timing.positive_full_view();
                    // A completed positive read must still match the current
                    // scope and the original request's deadline/cancel/epoch.
                    // Do not discard correct native evidence solely because
                    // producing it crossed the placement observation window.
                    // Both fresh views after a late AX reply must finish in
                    // the original placement budget, even the second view.
                    self.window_scope(c, lease.slot.home, scope, a)?;
                    a.observation()?;
                    if (late_ax_pair && self.sys.now() >= confirmation_until)
                        || (retrying_miss && !late_ax_pair && self.sys.now() >= until) {
                        self.failed = true;
                        return Err(Fault(TIMEOUT, Why::Uncertain));
                    }
                    retrying_miss = false;
                    hit += 1;
                    if hit >= 2 {
                        break seen;
                    }
                }
                Err(Fault(_, fault @ (Why::Membership | Why::Readback | Why::AXCannotComplete))) => {
                    // A first hidden AX query can itself outlive the 120 ms
                    // retry window. Placement is already proven both ways.
                    // Permit one new pair on the retained document only. A
                    // second miss, late start, show or conflicting result never
                    // receives this allowance. Neither deadline is restarted.
                    let now = self.sys.now();
                    if !late_ax_pair && !retrying_miss && hit == 0 && hidden && before_view < until
                        && fault == Why::AXCannotComplete && now >= until && now < confirmation_until
                        && !self.sys.transparent_canary(&bound.witness) {
                        a.observation()?;
                        late_ax_pair = true;
                    } else if late_ax_pair || now >= until {
                        self.failed = true;
                        return Err(Fault(TIMEOUT, Why::Uncertain));
                    }
                    hit = 0;
                    retrying_miss = true;
                }
                Err(e) => {
                    self.failed = true;
                    return Err(e);
                }
                Ok(seen) => {
                    trace_geometry("after-move", lease, original, seen);
                    self.failed = true;
                    return Err(unknown(Why::Identity));
                }
            }
            // A second positive view is a new native AX/CG and membership read,
            // bracketed by fresh scope/authority checks. It needs no timer gap.
            // Only a real unavailable or unsettled observation backs off.
            if retrying_miss {
                self.sys.wait(Duration::from_millis(4));
            }
        };
        bound.pending_target.set(None);
        a.fixture_membership_receipt(lease.window, target, hidden)?;
        timing.completed();
        Ok(confirmed)
    }
    fn hide(
        &mut self,
        c: i32,
        lease: Lease,
        expected: [f64; 4],
        route: Route,
        a: &impl Authority,
    ) -> Check<Seen> {
        let top = self.topology(c, lease.slot.home)?;
        // A normal hide belongs to the ordinary Desktop currently shown. Merely
        // changing Desktops never moves a window or rewrites another Desktop's group.
        if !top.iter().any(|d| d.id == lease.slot.home.id && d.current == 1) {
            return Err(unknown(Why::Scope));
        }
        if self.owned.len() >= LIMIT
            || self.owned.contains_key(&lease.window)
            || self.owned.values().any(|w| {
                w.lease.window.number == lease.window.number
                    || w.lease.member == lease.member
                    || w.lease.lifetime == lease.lifetime
            })
        {
            return Err(fail(Why::Conflict));
        }
        let witness = match self.remembered(lease) { Some(w) => w, None => self.sys.bind(lease.window)? };
        let original = self.view(c, lease, &witness, 0, false, None)?;
        if original.rect != expected {
            return Err(unknown(Why::Identity));
        }
        let sid = self.get_slot(c, lease, &witness, &top, a, false)?;
        self.owned.insert(
            lease.window,
            Bound {
                lease,
                witness,
                original: original.rect,
                pending_target: std::cell::Cell::new(None),
            },
        );
        self.visible.remove(&lease.window);
        self.moved(c, lease, sid, true, route, WindowScope::Transaction(&top), a, false)
    }
    fn hide_minimized(&mut self, c: i32, request: &Request, lease: Lease, route: Route,
                      a: &impl Authority, sibling: Option<&MinimizedSibling>) -> Check<Option<MinimizedHandoffEndpoint>> {
        let expected = [request.frame.x, request.frame.y, request.frame.width, request.frame.height];
        let top = self.topology(c, lease.slot.home)?;
        if !top.iter().any(|d| d.id == lease.slot.home.id && d.current == 1)
            || self.owned.len() >= LIMIT || self.owned.contains_key(&lease.window)
            || self.owned.values().any(|w| w.lease.window.number == lease.window.number
                || w.lease.member == lease.member || w.lease.lifetime == lease.lifetime) {
            return Err(fail(Why::Conflict));
        }
        let original = self.remembered(lease).ok_or(fail(Why::Unowned))?;
        let witness = self.sys.adopt_minimized(lease.window, &original).inspect_err(|&fault| trace_fault("minimized-original-binding", lease, 0, fault))?;
        let before = self.minimized_view(c, lease, &witness, 0).inspect_err(|&fault| trace_fault("minimized-before-move", lease, 0, fault))?;
        if before.rect != expected { return Err(unknown(Why::Identity)); }
        // An active app can make its last window key again when AXMinimized is
        // cleared, even on a hidden Space. Retain the actual alternate input
        // receiver before acquiring a slot. Never manufacture a handoff.
        let sibling = if let Some(request) = sibling {
            let q = &request.request;
            let named = Lease::from(q)?;
            let saved = self.visible.get(&named.window).filter(|s| s.lease == named).ok_or(fail(Why::Unowned))
                .inspect_err(|&fault| trace_fault("minimized-sibling-original-lease", named, 0, fault))?;
            if self.owned.contains_key(&named.window) { return Err(fail(Why::Conflict)); }
            let frame = [q.frame.x, q.frame.y, q.frame.width, q.frame.height];
            let hid = request.hid;
            if self.sys.physical_input()? != hid { return Err(unknown(Why::MinimizedFocus)); }
            if self.view(c, named, &saved.witness, 0, false, None)?.rect != frame { return Err(unknown(Why::Identity)); }
            Some((named, saved.witness.clone(), SiblingScope {
                connection: c, pid: lease.window.pid, birth: lease.window.birth, home: lease.slot.home.id, hidden: 0,
                target: lease.window.number, receiver: named.window.number, target_rect: before.rect, receiver_rect: frame, hid,
            }))
        } else { None };
        let origin = a.minimized_origin_input();
        let (focus, endpoint) = if let Some(hid) = origin {
            if sibling.is_some() { return Err(fail(Why::Conflict)); }
            let (focus, endpoint) = self.handoff_original_owner(request, &hid, a)?;
            if let Some((pid, birth, number)) = endpoint.window_identity() {
                let receiver = Window { pid, birth, number };
                let saved = self.visible.get(&receiver).filter(|saved|
                    saved.lease.slot.home == lease.slot.home && saved.lease.generation == lease.generation
                    && !self.owned.contains_key(&receiver)).ok_or(unknown(Why::MinimizedFocus))?;
                if !self.view(c, saved.lease, &saved.witness, 0, false, None)?.visible {
                    return Err(unknown(Why::MinimizedFocus));
                }
                self.sys.confirm_original_receiver(&focus, receiver, &saved.witness)?;
            }
            (focus, Some(endpoint))
        } else {
            (self.sys.minimized_focus(lease.window)
                .inspect_err(|&fault| trace_fault("minimized-focus-before-slot", lease, 0, fault))?, None)
        };
        let original_input = |sys: &P| -> Check<()> {
            if let Some(hid) = origin && sys.physical_input()? != hid { return Err(unknown(Why::MinimizedFocus)); }
            Ok(())
        };
        original_input(&self.sys)?;
        if let Some((_, receiver, proof)) = &sibling
            && self.sys.sibling_focus(&focus, &witness, receiver, proof)? != SiblingFocus::Receiver {
            return Err(unknown(Why::MinimizedFocus));
        }
        let sid = self.get_slot(c, lease, &witness, &top, a, true)?;
        self.scope(c, lease.slot.home, &top, a)?;
        self.sys.confirm_minimized_focus(lease.window, &focus)
            .inspect_err(|&fault| trace_fault("minimized-focus-before-move", lease, sid, fault))?;
        a.active()?;
        original_input(&self.sys)?;
        self.owned.insert(lease.window, Bound { lease, witness, original: before.rect,
            pending_target: std::cell::Cell::new(None) });
        self.visible.remove(&lease.window);
        let bound = &self.owned[&lease.window];
        bound.pending_target.set(Some(sid));
        if self.sys.move_window(c, route, lease.window, sid, 7) == Delivery::Refused {
            bound.pending_target.set(None); return Err(fail(Why::NoDelivery));
        }
        let until = self.sys.now() + DEADLINE;
        loop {
            self.scope(c, lease.slot.home, &top, a)?;
            if self.minimized_view(c, lease, &bound.witness, sid).is_ok() { break; }
            if self.sys.now() >= until { return Err(unknown(Why::Membership)); }
            self.sys.wait(Duration::from_millis(4));
        }
        bound.pending_target.set(None);
        // Clearing Dock minimization is safe only after exclusive hidden-Space
        // membership is independently observed. Never reveal first and hide later.
        a.active()?;
        original_input(&self.sys)?;
        let sibling = sibling.map(|(named, receiver, mut proof)| { proof.hidden = sid; (named, receiver, proof) });
        if let Some((named, receiver, proof)) = &sibling {
            if self.view(c, *named, receiver, sid, false, None)?.rect != proof.receiver_rect ||
               self.sys.sibling_focus(&focus, &bound.witness, receiver, proof)? != SiblingFocus::Receiver {
                return Err(unknown(Why::MinimizedFocus));
            }
        }
        if self.sys.clear_minimized(lease.window, &bound.witness, &focus, a) == Delivery::Refused {
            return Err(fail(Why::NoDelivery));
        }
        // AX deminiaturization is an AppKit animation, not a Space move ack.
        // Observe its completion through the same original witness; never send
        // set_minimized again or conceal a positive return to a managed desktop.
        let mut attempted_return = false;
        let mut observed_receiver = false;
        let started = self.sys.now();
        let until = started + MINIMIZE_COMPLETION_BUDGET;
        let mut consecutive = 0;
        let mut last = unknown(Why::Readback);
        loop {
            self.scope(c, lease.slot.home, &top, a)?;
            let forward = self.sys.spaces(c, lease.window.number);
            let reverse = self.sys.members(c, sid);
            let home = self.sys.members(c, lease.slot.home.id);
            let wid = u64::from(lease.window.number);
            let managed = self.topology(c, lease.slot.home)?;
            if managed != top { return Err(unknown(Why::Topology)); }
            let managed_ids: Rows = managed.iter().map(|desktop| desktop.id).collect();
            let managed_members: Vec<_> = managed.iter().map(|desktop| (desktop.id,
                if desktop.id == lease.slot.home.id { home.clone() } else { self.sys.members(c, desktop.id) })).collect();
            let escaped = forward.as_ref().is_ok_and(|ids| ids.iter().any(|id| managed_ids.contains(id)))
                || managed_members.iter().any(|(_, ids)| ids.as_ref().is_ok_and(|ids| ids.contains(&wid)));
            let lost_hidden = forward.as_ref().is_ok_and(|ids| !ids.contains(&sid))
                || reverse.as_ref().is_ok_and(|ids| !ids.contains(&wid));
            let managed_clear = managed_members.iter().all(|(_, ids)| ids.as_ref().is_ok_and(|ids| !ids.contains(&wid)));
            let confined = forward.as_ref().is_ok_and(|ids| *ids == Rows::from([sid]))
                && reverse.as_ref().is_ok_and(|ids| ids.contains(&wid))
                && managed_clear;
            let surface = self.sys.surface(lease.window);
            let minimized = self.sys.minimized(&bound.witness);
            if std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_some() {
                let additional = forward.as_ref().map_or(Vec::new(), |ids| ids.iter().filter(|&&id| id != sid).map(|&id|
                    format!("{{\"space\":{id},\"reportedType\":{}}}", self.sys.space_type(c,id).map_or("null".to_owned(), |kind| kind.to_string()))).collect::<Vec<_>>());
                let roster = managed.iter().map(|d| format!("[{},{}]",d.id,d.kind)).collect::<Vec<_>>().join(",");
                let presence = managed_members.iter().map(|(id,ids)| format!("{{\"space\":{id},\"contains\":{}}}",
                    ids.as_ref().map_or("null".to_owned(), |ids| ids.contains(&wid).to_string()))).collect::<Vec<_>>().join(",");
                eprintln!("{{\"event\":\"spacesMiniCompletionMembership\",\"window\":{},\"parking\":{sid},\"home\":{},\"forward\":{},\"hiddenContains\":{},\"homeContains\":{},\"escaped\":{escaped},\"lostHidden\":{lost_hidden},\"managedClear\":{managed_clear},\"managedRoster\":[{roster}],\"managedPresence\":[{presence}],\"additional\":[{}],\"cg\":{},\"cgError\":{},\"minimized\":{},\"minimizedError\":{},\"elapsedMS\":{}}}",
                    lease.window.number,lease.slot.home.id,
                    forward.as_ref().map_or("null".to_owned(),|ids|format!("{:?}",ids.iter().copied().collect::<Vec<_>>())),
                    reverse.as_ref().map_or("null".to_owned(),|ids|ids.contains(&wid).to_string()),
                    home.as_ref().map_or("null".to_owned(),|ids|ids.contains(&wid).to_string()),
                    additional.join(","),
                    surface.as_ref().map_or("null".to_owned(), |s|format!("{{\"onscreen\":{},\"frame\":{:?}}}",s.visible,s.rect)),
                    surface.as_ref().err().map_or("null".to_owned(), |e|(e.1 as u32).to_string()),
                    minimized.as_ref().map_or("null".to_owned(), |m|m.to_string()),
                    minimized.as_ref().err().map_or("null".to_owned(), |e|(e.1 as u32).to_string()),
                    self.sys.now().saturating_duration_since(started).as_millis());
            }
            if let Err(fault @ Fault(_, Why::Identity)) = surface { return Err(fault); }
            if escaped || lost_hidden { return Err(unknown(Why::Membership)); }
            // A second internal membership is only an unfinished observation.
            // The original hidden membership remains in both directions and the
            // complete managed catalogue has no target; no partial sample passes.
            let sample = match (surface, minimized) {
                (Err(fault), _) | (_, Err(fault)) => Err(fault),
                (_, Ok(true)) => Err(unknown(Why::MinimizedOrAX)),
                (Ok(_), Ok(false)) if confined => self.view(c, lease, &bound.witness, sid, true, None),
                _ => Err(unknown(Why::Readback)),
            };
            match sample {
                Ok(seen) if seen.rect == before.rect => {
                    if let Some((named, receiver, proof)) = &sibling {
                        if self.view(c, *named, receiver, sid, false, None)?.rect != proof.receiver_rect {
                            return Err(unknown(Why::Identity));
                        }
                        match self.sys.sibling_focus(&focus, &bound.witness, receiver, proof)? {
                            SiblingFocus::Receiver => {
                                self.scope(c, lease.slot.home, &top, a)?;
                                observed_receiver = true;
                            }
                            SiblingFocus::MinimizedOriginal if !attempted_return && !observed_receiver => {
                                self.scope(c, lease.slot.home, &top, a)?;
                                a.active()?;
                                if self.sys.now() >= until { return Err(Fault(TIMEOUT, Why::MinimizedFocus)); }
                                attempted_return = true;
                                let permitted = || self.sys.now() < until && self.scope(c, lease.slot.home, &top, a).is_ok()
                                    && a.active().is_ok() && self.sys.now() < until;
                                if self.sys.return_sibling_focus(&focus, &bound.witness, receiver, proof, &permitted) != Delivery::Accepted {
                                    return Err(unknown(Why::MinimizedFocus));
                                }
                                // Neither the action result nor its preimage can serve as a post-return proof.
                                continue;
                            }
                            SiblingFocus::MinimizedOriginal => return Err(unknown(Why::MinimizedFocus)),
                        }
                    } else {
                        self.sys.confirm_minimized_focus(lease.window, &focus)
                            .inspect_err(|&fault| trace_fault("minimized-focus-after-clear", lease, sid, fault))?;
                    }
                    a.observation()?;
                    consecutive += 1;
                }
                Ok(seen) => {
                    trace_geometry("minimized-completion-frame", lease, before, seen);
                    return Err(unknown(Why::Identity));
                }
                Err(fault @ Fault(_, Why::MinimizedOrAX | Why::AXCannotComplete | Why::Readback | Why::Membership)) => {
                    consecutive = 0; last = fault;
                }
                Err(fault) => return Err(fault),
            }
            let expired = self.sys.now() >= until;
            if (expired || consecutive == 2) && std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_some() {
                eprintln!("{{\"event\":\"spacesMiniCompletionFinal\",\"window\":{},\"parking\":{sid},\"completeObservations\":{consecutive},\"expired\":{expired},\"elapsedMS\":{},\"budgetMS\":{}}}",
                    lease.window.number,self.sys.now().saturating_duration_since(started).as_millis(),MINIMIZE_COMPLETION_BUDGET.as_millis());
            }
            if expired { return Err(last); }
            if consecutive == 2 {
                original_input(&self.sys)?;
                return Ok(endpoint);
            }
            self.sys.wait(Duration::from_millis(4).min(until.saturating_duration_since(self.sys.now())));
        }
    }
    fn restore_member(
        &mut self,
        c: i32,
        lease: Lease,
        route: Route,
        scope: WindowScope<'_>,
        a: &impl Authority,
        overview_return: bool,
    ) -> Check<Option<Seen>> {
        let sid = self.slots.get(&lease.slot).ok_or(fail(Why::Unowned))?.id;
        let Some(saved) = self.owned.get(&lease.window) else {
            if self
                .slots
                .get(&lease.slot)
                .is_some_and(|s| s.owner == lease)
                && self
                    .owned
                    .values()
                    .all(|other| other.lease.slot != lease.slot)
            {
                return Ok(None);
            }
            return Err(fail(Why::Unowned));
        };
        if saved.lease != lease {
            return Err(fail(Why::Identity));
        }
        // AppKit may briefly stop answering AX during a native picker transition.
        // Only the original retained release (not a new SHOW) can re-read this
        // pre-write classification. Never repeat a move or extend the request.
        let began = self.sys.now();
        let first = self.sys.minimized(&saved.witness)
            .inspect_err(|&fault| trace_fault("restore-minimized-read", lease, sid, fault));
        let minimized = match first {
            Err(fault @ Fault(UNKNOWN, Why::AXCannotComplete)) if scope.returning() => {
                let deadline = began + AX_OBSERVATION_BUDGET;
                if self.sys.now() >= deadline { return Err(fault); }
                self.window_scope(c, lease.slot.home, scope, a)?;
                if self.sys.now() >= deadline { return Err(fault); }
                let observed = self.sys.minimized(&saved.witness)
                    .inspect_err(|&error| trace_fault("restore-minimized-read-retry", lease, sid, error))?;
                self.window_scope(c, lease.slot.home, scope, a)?;
                if self.sys.now() >= deadline { return Err(fault); }
                // A newly observed minimization still needs the exact original
                // window and its parking membership before the minimized route.
                if observed {
                    self.minimized_view(c, lease, &saved.witness, sid)?;
                    if self.sys.now() >= deadline { return Err(fault); }
                }
                observed
            }
            other => other?,
        };
        if minimized {
            // An interrupted mini adoption still belongs to this lease. Return its
            // real Space membership while preserving its existing Dock minimization.
            self.window_scope(c, lease.slot.home, scope, a)?;
            a.active()?;
            if self.sys.move_window(c, route, lease.window, lease.slot.home.id, 15) == Delivery::Refused {
                return Err(fail(Why::NoDelivery));
            }
            let until = self.sys.now() + DEADLINE;
            loop {
                self.window_scope(c, lease.slot.home, scope, a)?;
                let membership = self.sys.spaces(c, lease.window.number)?;
                if !membership.contains(&sid) && !self.sys.members(c, sid)?.contains(&u64::from(lease.window.number))
                    && self.minimized_view(c, lease, &saved.witness, 0).is_ok() { break; }
                if self.sys.now() >= until { return Err(unknown(Why::RestoreFirst)); }
                self.sys.wait(Duration::from_millis(4));
            }
            self.owned.remove(&lease.window);
            if let Some(s) = self.slots.get_mut(&lease.slot) { s.owner = lease; }
            return Ok(None);
        }
        // A failed callback may have completed. Reconcile twice without replaying the move.
        // The overview variant also retains the original logical AX layout for
        // these two reads; it cannot clear an uncertain move by geometry alone.
        if overview_return && self.sys.restored_document_frame(&saved.witness)? != saved.original {
            return Err(unknown(Why::Identity));
        }
        let overview_frame = overview_return.then_some(saved.original);
        let confirmed = if self
            .window_view(c, lease, &saved.witness, sid, false, overview_frame, scope.returning())
            .is_ok()
        {
            self.window_scope(c, lease.slot.home, scope, a)?;
            self.window_view(c, lease, &saved.witness, sid, false, overview_frame, scope.returning())?;
            // Recovery of an already completed move still uses normal READBACK.
            None
        } else {
            Some(self.moved(c, lease, sid, false, route, scope, a, overview_return)?)
        };
        if let Some(saved) = self.owned.remove(&lease.window) {
            if !self.sys.transparent_canary(&saved.witness) {
                self.visible.insert(lease.window, Remembered { lease, witness: saved.witness, shown: None });
            }
        }
        if let Some(s) = self.slots.get_mut(&lease.slot) {
            s.owner = lease;
        }
        Ok(confirmed)
    }
    fn show(&mut self, c: i32, lease: Lease, route: Route, a: &impl Authority, overview_return: bool) -> Check<Option<Seen>> {
        let top = self.topology(c, lease.slot.home)?;
        self.show_in_scope(c, lease, route, WindowScope::Transaction(&top), a, overview_return)
    }
    fn show_in_scope(&mut self, c: i32, lease: Lease, route: Route, scope: WindowScope<'_>,
                     a: &impl Authority, overview_return: bool) -> Check<Option<Seen>> {
        let confirmed = self.restore_member(c, lease, route, scope, a, overview_return)?;
        self.cleanup(c, lease.slot, scope, a)?;
        Ok(confirmed)
    }
    fn read(&mut self, c: i32, lease: Lease, a: &impl Authority) -> Check<(Seen, bool)> {
        let mut timing = ReadTiming::new("read", lease.window, "opening-topology");
        let began = self.sys.now();
        let top = self.topology(c, lease.slot.home)?;
        if let Some(saved) = self.owned.get(&lease.window) {
            if saved.lease != lease {
                return Err(fail(Why::Identity));
            }
            timing.stage("lease-membership");
            let sid = self.slots.get(&lease.slot).ok_or(unknown(Why::Unowned))?.id;
            let m = self.sys.spaces(c, lease.window.number)?;
            let hidden = m == Rows::from([sid]);
            timing.stage("paired-window-observation");
            let seen = self.view(c, lease, &saved.witness, sid, hidden, None)?;
            timing.stage("closing-scope");
            self.scope(c, lease.slot.home, &top, a)?;
            timing.completed();
            Ok((seen, hidden))
        } else {
            if self.visible.len() >= LIMIT && !self.visible.contains_key(&lease.window) {
                return Err(fail(Why::Capacity));
            }
            timing.stage("window-binding");
            let shown = self.visible.get(&lease.window).filter(|saved| saved.lease == lease)
                .and_then(|saved| saved.shown.as_ref());
            let (w, parking) = if let Some(shown) = shown {
                // A destroyed parking Space cannot be queried as an empty Space.
                // Its proven removal must still agree with the complete inventory.
                let retained = self.slots.get(&lease.slot).is_some_and(|slot| slot.id == shown.original_parking);
                if self.sys.all(c)?.contains(&shown.original_parking) != retained ||
                   !top.iter().any(|d| d.id == lease.slot.home.id && d.current == 1) {
                    return Err(unknown(Why::Scope));
                }
                (shown.candidate.clone(), if retained { shown.original_parking } else { 0 })
            } else {
                (match self.remembered(lease) { Some(w) => w, None => self.sys.bind(lease.window)? }, 0)
            };
            timing.stage("paired-window-observation");
            // During initial enrollment an already identified visible receiver
            // may briefly stop answering AX. Restart the entire read on that
            // witness once, without binding again or issuing a window action.
            // Never borrow this recovery for a new lease or a managed Space.
            let mut retry_deadline = None;
            let seen = match self.view(c, lease, &w, parking, false, None) {
                Err(fault @ Fault(UNKNOWN, Why::AXCannotComplete))
                    if shown.is_none() && parking == 0 && self.slots.is_empty() && self.owned.is_empty()
                        && self.visible.get(&lease.window).is_some_and(|saved| saved.lease == lease)
                        && !self.sys.transparent_canary(&w) =>
                {
                    let deadline = began + AX_OBSERVATION_BUDGET;
                    if self.sys.now() >= deadline { return Err(fault); }
                    self.scope(c, lease.slot.home, &top, a)?;
                    if self.sys.now() >= deadline { return Err(fault); }
                    timing.stage("repeat-initial-visible-pair");
                    retry_deadline = Some(deadline);
                    self.view(c, lease, &w, 0, false, None)?
                }
                result => result?,
            };
            if let Some(shown) = shown {
                if !seen.visible || seen.rect != shown.original_frame || self.sys.restored_document_frame(&w)? != seen.rect {
                    return Err(unknown(Why::Identity));
                }
                if self.sys.all(c)?.contains(&shown.original_parking) != (parking != 0) {
                    return Err(unknown(Why::Membership));
                }
            }
            timing.stage("closing-scope");
            self.scope(c, lease.slot.home, &top, a)?;
            if shown.is_some() { a.observation()?; }
            if let Some(deadline) = retry_deadline {
                a.observation()?;
                if self.sys.now() >= deadline { return Err(unknown(Why::AXCannotComplete)); }
            }
            if !self.sys.transparent_canary(&w) {
                self.visible.insert(lease.window, Remembered { lease, witness: w, shown: None });
            }
            timing.completed();
            Ok((seen, false))
        }
    }
    fn trial(
        &mut self,
        c: i32,
        lease: Lease,
        expected: [f64; 4],
        route: Route,
        a: &impl Authority,
    ) -> Check<()> {
        if lease.window.pid != std::process::id() as i32
            || !self.owned.is_empty()
            || !self.slots.is_empty()
        {
            return Err(fail(Why::TrialOwnWindow));
        }
        if self.sys.flags() & (if route == Route::Classic { 2 } else { 4 }) == 0 {
            return Err(Fault(UNSUPPORTED, Why::Symbols));
        }
        // A new trial is a new intent. No alternative route is attempted after ambiguous delivery.
        self.route = None;
        let hidden = self.hide(c, lease, expected, route, a);
        let restored = if self.owned.contains_key(&lease.window) {
            self.show(c, lease, route, a, false).map(|_| ())
        } else if self.slots.contains_key(&lease.slot) {
            let top = self.topology(c, lease.slot.home)?;
            self.cleanup(c, lease.slot, WindowScope::Transaction(&top), a)
        } else {
            Ok(())
        };
        if restored.is_err() || !self.slots.is_empty() || !self.owned.is_empty() {
            self.failed = true;
            self.route = Some(route);
            return Err(unknown(Why::RestoreFirst));
        }
        hidden?;
        restored?;
        if self.failed {
            return Err(fail(Why::Health));
        }
        self.route = Some(route);
        Ok(())
    }
    /// While windows are parked, read one enrolled window per tick. No timer, system
    /// read or reference survives an empty state. Recovery still requires Swift's
    /// original member identity and a fresh authorization for each system write.
    fn observe_health(&mut self) {
        if self.owned.is_empty() || self.failed || self.route.is_none() {
            return;
        }
        let now = self.sys.now();
        if self.next_tick.is_some_and(|t| now < t) {
            return;
        }
        let index = self.tick_cursor % self.owned.len();
        self.tick_cursor = index + 1;
        let lease = self.owned.values().nth(index).unwrap().lease;
        // This tick observes one original lease and its hidden Space. Reaping
        // unrelated slots or read-only visible bindings would spend its budget
        // before that observation starts. Commands and release still reap all.
        let members: Vec<_> = self.owned.values().filter(|bound| bound.lease.slot == lease.slot)
            .map(|bound| bound.lease.window).collect();
        let gone: Vec<_> = members.iter().copied()
            .filter(|window| self.sys.departed(*window).is_ok_and(|gone| gone)).collect();
        for window in &gone { self.owned.remove(window); }
        let selected_departed = !self.owned.contains_key(&lease.window);
        if std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_some() {
            eprintln!("{{\"event\":\"spacesHealthPreparation\",\"window\":{},\"pid\":{},\"slotMembers\":{},\"departed\":{},\"selectedDeparted\":{},\"elapsedMS\":{},\"budgetMS\":{}}}",
                lease.window.number,lease.window.pid,members.len(),gone.len(),selected_departed,
                self.sys.now().saturating_duration_since(now).as_millis(),AX_OBSERVATION_BUDGET.as_millis());
        }
        // A confirmed departure ends this observation, without rebinding the
        // number, selecting another window or reporting a healthy sample.
        if selected_departed {
            self.next_tick = Some(self.sys.now() + Duration::from_millis(350));
            return;
        }
        let mut phase = "health-preparation";
        let mut parking = 0;
        let deadline = Passive { until: now + AX_OBSERVATION_BUDGET,
            exhausted: std::cell::Cell::new(false) };
        let result = (|| -> Check<()> {
            deadline.observation_at(self.sys.now())?;
            deadline.observation()?;
            phase = "health-connection";
            let c = self.connection.ok_or(unknown(Why::Connection))?;
            let sid = self.slots.get(&lease.slot).ok_or(unknown(Why::Unowned))?.id;
            parking = sid;
            phase = "health-occupants";
            self.occupants(c, lease.slot, sid)?;
            phase = "health-owned-readback";
            if !self.read(c, lease, &deadline)?.1 {
                return Err(unknown(Why::Membership));
            }
            // A native call can finish after its permit was checked. A late
            // complete view still cannot count as a completed passive sample.
            deadline.observation_at(self.sys.now())
        })();
        // A slow native read must not make the next idle tick immediately due.
        self.next_tick = Some(self.sys.now() + Duration::from_millis(350));
        if let Err(fault) = result {
            let deferred = matches!(fault, Fault(_, Why::AXCannotComplete)) ||
                (deadline.exhausted.get() && matches!(fault, Fault(TIMEOUT, Why::Readback)));
            // An absent AX reply ends this passive tick without a recovery loop.
            // Keep the complete owner proof pending; the next explicit command
            // must freshly read every original before it can grant a write.
            // Native identity/membership/readback faults still stop immediately.
            if !deferred { trace_fault(phase, lease, parking, fault); }
            if std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_some() {
                eprintln!("{{\"event\":\"{}\",\"window\":{},\"pid\":{},\"parking\":{parking},\"detail\":{},\"completeObservations\":0,\"elapsedMS\":{},\"budgetMS\":{}}}",
                    if deferred { "spacesHealthReadDeferred" } else { "spacesHealthReadFailed" },
                    lease.window.number,lease.window.pid,fault.1 as u32,self.sys.now().saturating_duration_since(now).as_millis(),deadline.until.saturating_duration_since(now).as_millis());
            }
            if deferred { self.pending_health = true; }
            else { self.failed = true; }
        }
    }

    fn reap_departed(&mut self) {
        let gone: Vec<_> = self.owned.keys().copied()
            .filter(|w| self.sys.departed(*w).is_ok_and(|gone| gone)).collect();
        for window in gone { self.owned.remove(&window); }
        let gone: Vec<_> = self.visible.keys().copied()
            .filter(|w| self.sys.departed(*w).is_ok_and(|gone| gone)).collect();
        for window in gone { self.visible.remove(&window); }
    }

    /// An explicit health command can meet the same temporary AX transport
    /// failure as the passive tick. Recovery remains inside this command's
    /// original authority and deadline; no failed owner is ever revived.
    fn command_health(&mut self, c: i32, a: &impl Authority, began: Instant) -> Check<()> {
        let leases: Vec<_> = self.owned.values().map(|saved| saved.lease).collect();
        let deadline = began + AX_UNAVAILABLE_RECOVERY_BUDGET;
        let mut unavailable = None;
        let mut previous = None;
        let mut attempts = 0;
        let mut confirmed = 0;
        let result = loop {
            // Cancellation or an expired caller deadline always wins, including
            // after a native call returned and between the two complete proofs.
            if let Err(fault) = a.observation() { break Err(fault); }
            if unavailable.is_some() && self.sys.now() >= deadline {
                break Err(unavailable.unwrap());
            }
            attempts += 1;
            let recovering = unavailable.is_some();
            let sample = (|| -> Check<_> {
                let mut windows = Vec::with_capacity(leases.len());
                for &lease in &leases {
                    a.observation()?;
                    if recovering && self.sys.now() >= deadline { return Err(unavailable.unwrap()); }
                    let (seen, hidden) = self.read(c, lease, a)?;
                    if !hidden { return Err(unknown(Why::Membership)); }
                    windows.push((lease.window, seen.rect));
                }
                let mut slots = Vec::with_capacity(self.slots.len());
                for (&slot, space) in &self.slots {
                    a.observation()?;
                    if recovering && self.sys.now() >= deadline { return Err(unavailable.unwrap()); }
                    let occupants = self.occupants(c, slot, space.id)?;
                    slots.push((slot, space.id, occupants));
                }
                // One closing system inventory must contain every parking Space
                // together. Keep its full contents (including repeated fullscreen
                // IDs) in this proof only. Recovery reads a new one on each pass.
                let inventory = if slots.is_empty() {
                    Vec::new()
                } else {
                    a.observation()?;
                    if recovering && self.sys.now() >= deadline { return Err(unavailable.unwrap()); }
                    let ids = self.sys.all(c)?;
                    if slots.iter().any(|(_, id, _)| !ids.contains(id)) {
                        return Err(unknown(Why::Membership));
                    }
                    ids
                };
                a.observation()?;
                Ok((windows, slots, inventory))
            })();
            if let Err(fault) = a.observation() { break Err(fault); }
            match sample {
                Err(fault @ Fault(_, Why::AXCannotComplete)) => {
                    // Only an absent AX transport result is retryable. Every
                    // retry starts the entire owned-window/Space proof again.
                    if unavailable.is_none() && std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_some() {
                        eprintln!("{{\"event\":\"spacesCommandHealthRetry\",\"phase\":\"ax-unavailable\",\"elapsedMS\":{},\"budgetMS\":{}}}",
                            self.sys.now().saturating_duration_since(began).as_millis(), AX_UNAVAILABLE_RECOVERY_BUDGET.as_millis());
                    }
                    unavailable = Some(fault);
                    previous = None;
                    confirmed = 0;
                }
                Ok(proof) if unavailable.is_some() => {
                    if self.sys.now() >= deadline { break Err(unavailable.unwrap()); }
                    confirmed += 1;
                    if let Some(first) = previous {
                        if first != proof { break Err(unknown(Why::Readback)); }
                        break Ok(());
                    }
                    previous = Some(proof);
                }
                // Healthy commands retain one complete pass. Positive bad
                // identity, minimization, membership or any other failure stops.
                other => break other.map(|_| ()),
            }
            let remaining = deadline.saturating_duration_since(self.sys.now());
            self.sys.wait(Duration::from_millis(4).min(remaining));
        };
        if unavailable.is_some() && std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_some() {
            eprintln!("{{\"event\":\"spacesCommandHealthRetry\",\"phase\":\"{}\",\"attempts\":{attempts},\"completeObservations\":{confirmed},\"elapsedMS\":{},\"budgetMS\":{},\"status\":{},\"detail\":{}}}",
                if result.is_ok() { "recovered" } else { "failed" },
                self.sys.now().saturating_duration_since(began).as_millis(), AX_UNAVAILABLE_RECOVERY_BUDGET.as_millis(),
                result.as_ref().err().map_or(PASS, |f| f.0), result.as_ref().err().map_or(Why::Health as u32, |f| f.1 as u32));
        }
        // A later single-window passive read cannot discharge this obligation.
        // Only this complete owned-window and hidden-Space proof can do so.
        if result.is_ok() { self.pending_health = false; }
        result
    }

    fn owes_owner_visibility(&self) -> bool {
        self.owner_return.is_some() || self.sys.owner_return_marker()
    }

    // This preparation is private to the original worker. There is no general
    // submission for application visibility. A sample cannot grant a hide.
    fn prepare_original_owner_return(&mut self, r: &Request, ticket: u64, hid: &[u32; 5], a: &impl Authority) -> Check<()> {
        a.active()?;
        let lease = Lease::from(r)?;
        if r.operation != HIDE_MINIMIZED || !r.valid() || ticket == 0 || a.original_ticket()!=Some((ticket,r.epoch)) || self.failed || self.route.is_none() || self.owes_owner_visibility() ||
           self.visible.keys().any(|w| w.pid == lease.window.pid && w.birth == lease.window.birth && *w != lease.window) ||
           self.owned.contains_key(&lease.window) || self.sys.physical_input()? != *hid {
            return Err(unknown(Why::Conflict));
        }
        let saved = self.visible.get(&lease.window).filter(|saved| saved.lease == lease).ok_or(fail(Why::Unowned))?;
        let witness = self.sys.adopt_minimized(lease.window, &saved.witness)?;
        let c = self.connect()?;
        let top = self.topology(c, lease.slot.home)?;
        self.scope(c, lease.slot.home, &top, a)?;
        let expected = [r.frame.x,r.frame.y,r.frame.width,r.frame.height];
        if self.minimized_view(c,lease,&witness,0)?.rect != expected { return Err(unknown(Why::Identity)); }
        a.active()?;
        let mut others = self.owned.values().filter(|bound| bound.lease.window.pid == r.pid && bound.lease.window.birth == r.birth);
        let peer = if let Some(bound) = others.next() {
            let named = bound.lease;
            let space = self.slots.get(&named.slot).ok_or(unknown(Why::Unowned))?;
            if others.next().is_some() || named.slot.home != lease.slot.home || named.generation != lease.generation ||
                named.member == lease.member || named.lifetime == lease.lifetime || named.slot.group == lease.slot.group ||
                space.destroy_issued || bound.pending_target.get().is_some() || space.id == 0 || space.id == r.native_id ||
                self.view(c,named,&bound.witness,space.id,true,None)?.rect != bound.original { return Err(unknown(Why::Conflict)); }
            let descriptor=a.original_held_peer().ok_or(unknown(Why::Unowned))?;
            if !r.names_held_minimization_peer(&descriptor) || descriptor.native_id!=space.id ||
                descriptor.window!=named.window.number || descriptor.group!=named.slot.group || descriptor.member!=named.member ||
                descriptor.lifetime!=named.lifetime || bound.original!=[descriptor.frame.x,descriptor.frame.y,descriptor.frame.width,descriptor.frame.height] {
                return Err(unknown(Why::Conflict));
            }
            Some(OwnerReturnPeer { lease:named, parking:space.id, frame:bound.original, witness:&bound.witness })
        } else {
            if a.original_held_peer().is_some() {return Err(unknown(Why::Unowned));}
            None
        };
        let (token, durable) = self.sys.prepare_owner_return(r,ticket,c,&witness,hid,peer)?;
        // Even a partial file creation is owned until the exact worker returns it.
        self.owner_return = Some(OriginalOwnerReturn { token, lease, intent:r.intent, epoch:r.epoch, ticket,
            hid:*hid, durable, may_have_dispatched:false, unhide_sent:false });
        if !durable { return Err(unknown(Why::RestoreFirst)); }
        a.active()
    }

    fn seal_original_owner_return(&mut self,r:&Request,ticket:u64,a:&impl Authority) -> Check<()> {
        a.active()?;
        let debt=self.owner_return.as_mut().ok_or(unknown(Why::Unowned))?;
        if self.failed || !r.valid() || a.original_ticket()!=Some((ticket,r.epoch)) || r.operation!=HIDE_MINIMIZED || debt.lease!=Lease::from(r)? || debt.ticket!=ticket ||
           debt.intent!=r.intent || debt.epoch!=r.epoch || !debt.durable || debt.may_have_dispatched ||
           self.sys.physical_input()?!=debt.hid { return Err(unknown(Why::Conflict)); }
        self.sys.seal_owner_return(&debt.token)?;
        debt.may_have_dispatched=true;
        a.active()
    }

    fn handoff_original_owner(&mut self, r: &Request, hid: &[u32; 5], a: &impl Authority)
        -> Check<(P::MinimizedFocus, MinimizedHandoffEndpoint)> {
        let (ticket, epoch) = a.original_ticket().ok_or(unknown(Why::Conflict))?;
        if epoch != r.epoch { return Err(fail(Why::Stale)); }
        self.prepare_original_owner_return(r, ticket, hid, a)?;
        self.seal_original_owner_return(r, ticket, a)?;
        let debt = self.owner_return.as_mut().ok_or(unknown(Why::RestoreFirst))?;
        self.sys.hide_original_owner(&debt.token, a)?;
        // Only the same dispatched operation may wait for its fresh AX state.
        // Identity, input and receiver changes still stop this ticket.
        let deadline = self.sys.now() + Duration::from_millis(450);
        loop {
            self.sys.wait(Duration::from_millis(25));
            a.active()?;
            if self.sys.now() >= deadline { return Err(unknown(Why::RestoreFirst)); }
            let observation = self.sys.observe_owner_return(&debt.token, OwnerReturnRead::Transaction)?;
            if self.sys.now() >= deadline { return Err(unknown(Why::RestoreFirst)); }
            match observation {
                OwnerReturnObservation::Hidden => break,
                OwnerReturnObservation::OriginalStillFront | OwnerReturnObservation::VisibilityPending => continue,
                _ => return Err(unknown(Why::MinimizedFocus)),
            }
        }
        self.sys.unhide_original_owner(&debt.token, OwnerReturnRead::Transaction, a)?;
        debt.unhide_sent = true;
        let deadline = self.sys.now() + Duration::from_millis(450);
        let mut rereading_finder = false;
        loop {
            self.sys.wait(Duration::from_millis(25));
            a.active()?;
            if self.sys.now() >= deadline { return Err(unknown(Why::RestoreFirst)); }
            let observation = self.sys.observe_owner_return(&debt.token, OwnerReturnRead::Transaction)?;
            if self.sys.now() >= deadline { return Err(unknown(Why::RestoreFirst)); }
            match observation {
                OwnerReturnObservation::Visible => break,
                OwnerReturnObservation::Hidden | OwnerReturnObservation::VisibilityPending if !rereading_finder => continue,
                OwnerReturnObservation::RetainedFinderFrontmostGap if !rereading_finder && self.sys.now() < deadline => {
                    // All original identities survived a missing AXFrontmost. A single
                    // fresh, complete observation must return before the same deadline.
                    rereading_finder = true;
                }
                _ => return Err(unknown(Why::RestoreFirst)),
            }
        }
        self.sys.wait(Duration::from_millis(20));
        a.active()?;
        let (focus, endpoint) = self.sys.returned_owner_focus(&debt.token)?;
        if !endpoint.accepts(r) || self.sys.physical_input()? != *hid { return Err(unknown(Why::MinimizedFocus)); }
        self.sys.complete_owner_return(&debt.token, OwnerReturnObservation::Visible)?;
        self.owner_return = None;
        if self.sys.owner_return_marker() { return Err(unknown(Why::RestoreFirst)); }
        a.active()?;
        Ok((focus, endpoint))
    }

    fn reconcile_owner_return(&mut self, a: &impl Authority) -> Check<()> {
        let Some(debt) = self.owner_return.as_mut() else {
            return if self.sys.owner_return_marker() { Err(unknown(Why::RestoreFirst)) } else { Ok(()) };
        };
        a.observation()?;
        let mut first = if debt.may_have_dispatched {
            self.sys.observe_owner_return(&debt.token, OwnerReturnRead::Release)?
        } else {
            OwnerReturnObservation::HideNotSent
        };
        if first == OwnerReturnObservation::HideNotSent {
            self.sys.abort_unsent_owner_return(&debt.token)?;
        } else {
            if first == OwnerReturnObservation::Hidden {
                if debt.unhide_sent { return Err(unknown(Why::RestoreFirst)); }
                self.sys.wait(Duration::from_millis(20));
                a.active()?;
                self.sys.unhide_original_owner(&debt.token, OwnerReturnRead::Release, a)?;
                debt.unhide_sent = true;
                self.sys.wait(Duration::from_millis(20));
                a.observation()?;
                first = self.sys.observe_owner_return(&debt.token, OwnerReturnRead::Release)?;
            }
            if !matches!(first, OwnerReturnObservation::Visible | OwnerReturnObservation::Exited | OwnerReturnObservation::ExternallyReturned) { return Err(unknown(Why::RestoreFirst)); }
            self.sys.wait(Duration::from_millis(20));
            a.observation()?;
            self.sys.complete_owner_return(&debt.token, first)?;
        }
        self.owner_return = None;
        if self.sys.owner_return_marker() { return Err(unknown(Why::RestoreFirst)); }
        Ok(())
    }

    /// Shutdown is driven by retained leases, so closed windows or a changed UI
    /// roster cannot strand the remaining windows. Each surviving window is still
    /// checked against its process birth, AX reference and hidden Space membership.
    fn release_all(&mut self, c: i32, a: &impl Authority, overview_return: bool) -> Check<()> {
        a.active()?;
        if self.launch.as_ref().is_some_and(|p| !p.cleaned) {
            let route = a.approved_route().ok_or(Fault(UNSUPPORTED, Why::Disabled))?;
            // The Host/old foreground can have exited. Release proves only that
            // our exact panel, windows and Space are gone; it never qualifies a
            // launch or changes the user's newer focus to recreate the old state.
            self.finish_canary(c, route, a, false)?;
        }
        self.reap_departed();
        let route = self.route.or_else(|| a.approved_route())
            .ok_or(Fault(UNSUPPORTED, Why::Disabled))?;
        // A visibility debt is created and settled before the original source
        // can acquire a parking slot. An older same-owner held peer must remain
        // in its recorded slot while the original worker proves the return.
        if self.owes_owner_visibility() {
            self.reconcile_owner_return(a)?;
        }
        let leases: Vec<_> = self.owned.values().map(|b| b.lease).collect();
        let mut error = None;
        for lease in leases {
            let returned = (|| {
                let parking = self.slots.get(&lease.slot).ok_or(fail(Why::Unowned))?.id;
                let scope = WindowScope::OriginalHome { parking };
                self.window_scope(c, lease.slot.home, scope, a)?;
                self.show_in_scope(c, lease, route, scope, a, overview_return)
            })();
            if let Err(e) = returned {
                trace_fault("release-member", lease, self.slots.get(&lease.slot).map_or(0, |s| s.id), e);
                error = Some(e);
            }
        }
        let empty: Vec<_> = self.slots.keys().copied()
            .filter(|slot| !self.owned.values().any(|b| b.lease.slot == *slot)).collect();
        for slot in empty {
            let scope = WindowScope::OriginalHome { parking: self.slots[&slot].id };
            match self.cleanup(c, slot, scope, a) {
                Ok(()) => (), Err(e) => error = Some(e),
            }
        }
        if let Some(error) = error { return Err(error); }
        self.reconcile_owner_return(a)?;
        if !self.owned.is_empty() || !self.slots.is_empty() { return Err(unknown(Why::RestoreFirst)); }
        self.visible.clear();
        Ok(())
    }

    fn run(&mut self, r: &Request, a: &impl Authority) -> Outcome {
        self.run_with_sibling(r, a, None)
    }
    fn run_with_sibling(&mut self, r: &Request, a: &impl Authority, sibling: Option<&MinimizedSibling>) -> Outcome {
        if sibling.is_some_and(|s| !r.names_minimized_sibling(&s.request)) { return Outcome::new(UNSUPPORTED); }
        let mut out = Outcome::new(UNKNOWN);
        let mut detail = Why::Ready;
        let request_began = self.sys.now();
        let res = (|| -> Check<()> {
            a.observation()?;
            let c = self.connect()?;
            self.reap_departed();
            if r.operation == RELEASE_SPACES {
                if !r.valid() { return Err(fail(Why::Identity)); }
                self.release_all(c, a, r.flags == SPACES_OVERVIEW_RETURN)?;
                out.status = PASS;
                out.flags = MEMBERSHIP_VALID;
                detail = Why::Cleanup;
                return Ok(());
            }
            if self.owes_owner_visibility() { return Err(unknown(Why::RestoreFirst)); }
            if r.operation == PROBE {
                // Symbol availability is diagnostic only; no operating capability or health is granted.
                let flags = self.sys.flags();
                out.status = if self.route.is_some() && !self.failed && !self.pending_health {
                    PASS
                } else {
                    UNKNOWN
                };
                if out.status == PASS {
                    out.flags = HEALTHY;
                }
                detail = if flags & 4 != 0 {
                    Why::BridgeRoute
                } else if flags & 2 != 0 {
                    Why::ClassicRoute
                } else {
                    Why::Symbols
                };
                return Ok(());
            }
            if r.operation == HEALTH {
                if self.route.is_none() || self.failed {
                    return Err(unknown(Why::RestoreFirst));
                }
                self.command_health(c, a, request_began)?;
                out.flags = HEALTHY;
                out.status = PASS;
                detail = Why::Health;
                return Ok(());
            }
            if matches!(r.operation, LAUNCH | CLEAN_LAUNCH) {
                if !r.valid() {
                    return Err(fail(Why::Identity));
                }
                let route = a
                    .approved_route()
                    .ok_or(Fault(UNSUPPORTED, Why::Disabled))?;
                a.active()?;
                if r.operation == LAUNCH {
                    self.start_canary(c, route, r.intent, a)?;
                } else {
                    self.finish_canary(c, route, a, true)?;
                }
                let proof = self.launch.as_ref().ok_or(unknown(Why::Readback))?;
                out.native_id = proof.home.map_or(0, |h| h.id);
                out.flags = CG_VALID | MEMBERSHIP_VALID | PROBE_CLEAN_FLAGS;
                if r.operation == LAUNCH {
                    out.flags |= HEALTHY;
                }
                out.status = PASS;
                detail = if r.operation == LAUNCH {
                    Why::LaunchPassed
                } else {
                    Why::ProbeClosed
                };
                return Ok(());
            }
            if self.launch.as_ref().is_some_and(|p| !p.cleaned) {
                return Err(unknown(Why::RestoreFirst));
            }
            let lease = Lease::from(r)?;
            let requested = [r.frame.x, r.frame.y, r.frame.width, r.frame.height];
            if r.operation == READBACK {
                let (s, hidden) = self.read(c, lease, a)?;
                out.frame = Rect {
                    x: s.rect[0],
                    y: s.rect[1],
                    width: s.rect[2],
                    height: s.rect[3],
                };
                out.flags = AX_VALID
                    | CG_VALID
                    | MEMBERSHIP_VALID
                    | if hidden { HIDDEN | OWNED } else { VISIBLE };
                out.native_id = if hidden {
                    self.slots[&lease.slot].id
                } else {
                    lease.slot.home.id
                };
                out.status = PASS;
                return Ok(());
            }
            a.active()?;
            if r.operation == TRIAL && lease.window.pid != std::process::id() as i32 {
                return Err(fail(Why::TrialOwnWindow));
            }
            if r.operation != TRIAL && self.route.is_none() {
                return Err(Fault(UNSUPPORTED, Why::Disabled));
            }
            if let Some(saved) = self.owned.get(&lease.window) {
                if saved.lease != lease || (r.operation == HIDE && saved.original != requested) {
                    return Err(unknown(Why::Identity));
                }
            }
            if self.seen_intents.len() >= 65536 || !self.seen_intents.insert(r.intent) {
                return Err(fail(Why::Stale));
            }
            if r.operation == TRIAL {
                if self.failed {
                    return Err(unknown(Why::RestoreFirst));
                }
                let route = if r.flags & TRIAL_CLASSIC != 0 {
                    Route::Classic
                } else {
                    Route::Bridge
                };
                self.trial(c, lease, requested, route, a)?;
                detail = Why::TrialPassed;
                out.flags = HEALTHY | VISIBLE | AX_VALID | CG_VALID | MEMBERSHIP_VALID;
            } else {
                let route = self.route.ok_or(Fault(UNSUPPORTED, Why::Disabled))?;
                if self.failed && r.operation != RESTORE {
                    return Err(unknown(Why::RestoreFirst));
                }
                if self.pending_health && matches!(r.operation, HIDE | HIDE_MINIMIZED | SHOW) {
                    // Use this request's original authority and deadline before
                    // its unchanged write preflight. Recovery never waits here.
                    self.command_health(c, a, request_began)?;
                }
                match r.operation {
                    HIDE | HIDE_MINIMIZED => {
                        if r.operation == HIDE_MINIMIZED { out.minimization_handoff = self.hide_minimized(c, r, lease, route, a, sibling)?; }
                        else {
                            // Return the last actual original-window view from
                            // this move's complete pair, not the requested frame.
                            let seen = self.hide(c, lease, requested, route, a)?;
                            out.frame = Rect { x: seen.rect[0], y: seen.rect[1],
                                width: seen.rect[2], height: seen.rect[3] };
                        }
                        detail = Why::HideVerified;
                        out.flags = HIDDEN | OWNED;
                    }
                    SHOW | RESTORE => {
                        let remains_minimized = self.owned.get(&lease.window)
                            .map(|b| self.sys.minimized(&b.witness)).transpose()?.unwrap_or(false);
                        let shown = self.owned.get(&lease.window).filter(|_| r.operation == SHOW && !remains_minimized)
                            .and_then(|bound| Some(ShownDocument {
                                candidate: self.sys.restored_document_candidate(&bound.witness)?,
                                original_frame: bound.original,
                                original_parking: self.slots.get(&lease.slot)?.id,
                            }));
                        let confirmed = self.show(c, lease, route, a, false)?;
                        let needs_document_readback = shown.is_some();
                        if let (Some(shown), Some(saved)) = (shown, self.visible.get_mut(&lease.window)) {
                            saved.shown = Some(shown);
                        }
                        // An interrupted yellow-button adoption can return to its
                        // original Dock state. That is clean release, not visible-window success.
                        if remains_minimized { return Err(unknown(Why::MinimizedOrAX)); }
                        // The normal document's move already returned two full
                        // views. Publish the last actual one only after the empty
                        // parking Space has also completed its checked cleanup.
                        // Yellow-document re-enrollment and recovery keep READBACK.
                        if r.operation == SHOW && !needs_document_readback {
                            if let Some(seen) = confirmed.filter(|seen| seen.visible) {
                                out.frame = Rect { x: seen.rect[0], y: seen.rect[1],
                                    width: seen.rect[2], height: seen.rect[3] };
                            }
                        }
                        detail = Why::ShowVerified;
                        out.flags = VISIBLE;
                    }
                    _ => return Err(Fault(UNSUPPORTED, Why::Disabled)),
                }
                out.flags |= AX_VALID | CG_VALID | MEMBERSHIP_VALID;
            }
            out.native_id = if out.flags & HIDDEN != 0 {
                self.slots.get(&lease.slot).ok_or(unknown(Why::Unowned))?.id
            } else {
                lease.slot.home.id
            };
            out.status = PASS;
            Ok(())
        })();
        if let Err(Fault(s, d)) = res {
            if matches!(r.operation, HEALTH | HIDE | HIDE_MINIMIZED | SHOW)
                && (!self.owned.is_empty() || !self.slots.is_empty() || self.owes_owner_visibility())
            {
                self.failed = true;
            }
            out.status = s;
            detail = d;
        }
        out.detail = detail as u32;
        out.owned = (self.owned.len()
            + self
                .slots
                .values()
                .filter(|s| !self.owned.values().any(|w| w.lease.slot == s.owner.slot))
                .count()) as u32;
        if self.launch.as_ref().is_some_and(|p| !p.cleaned) {
            out.owned = out.owned.saturating_add(1);
        }
        if self.owes_owner_visibility() { out.owned = out.owned.saturating_add(1); }
        if out.owned > 0 {
            out.flags |= OWNED;
        }
        out
    }
}
pub struct Spaces(State<system::System>);
impl Spaces {
    pub fn candidate() -> Self {
        let mut platform = system::System::default();
        platform.candidate = true;
        Self(State::new(platform))
    }
}
impl Default for Spaces {
    fn default() -> Self {
        Self(State::new(system::System::default()))
    }
}
impl WindowEngine for Spaces {
    fn execute(&mut self, r: &Request, c: &Control) -> Outcome {
        self.0.run(r, c)
    }
    fn execute_with_sibling(&mut self, r: &Request, sibling: &MinimizedSibling, c: &Control) -> Outcome {
        self.0.run_with_sibling(r, c, Some(sibling))
    }
    fn tick(&mut self) {
        self.0.observe_health()
    }
}

#[cfg(test)]
mod tests;
