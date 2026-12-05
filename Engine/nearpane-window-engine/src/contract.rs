//! C records contain no pointers or padding-dependent semantic values.
use std::sync::{
    Arc,
    atomic::{AtomicBool, AtomicU64, Ordering},
};
use std::time::Instant;

#[path = "corner/guardian/peer.rs"]
mod guardian_peer;
pub(crate) use guardian_peer::GuardianPeer;

pub const ABI: u32 = 1;
pub const CORNER: u32 = 1;
pub const SPACES: u32 = 2;
pub const PROBE: u32 = 1;
pub const READBACK: u32 = 2;
pub const HIDE: u32 = 3;
pub const SHOW: u32 = 4;
pub const RESTORE: u32 = 5;
pub const HEALTH: u32 = 6;
pub const TRIAL: u32 = 7;
pub const LAUNCH: u32 = 8;
pub const CLEAN_LAUNCH: u32 = 9;
pub const CORNER_PARK_ACCESS: u32 = 10;
pub const CORNER_DISPLAY_MATERIAL: u32 = 11;
pub const CORNER_RETIREMENT_SURFACE: u32 = 12;
/// Restore every window still owned by this Spaces session, then destroy its empty Spaces.
pub const RELEASE_SPACES: u32 = 13;
/// Adopt an explicit post-launch yellow-button event; never an initial Dock inventory.
pub const HIDE_MINIMIZED: u32 = 14;
/// Explicit development/product candidate. It is never a reviewed release qualification.
pub const SPACES_CANDIDATE: u32 = 2;
pub const PASS: u32 = 0;
pub const FAIL: u32 = 1;
pub const UNKNOWN: u32 = 2;
pub const UNSUPPORTED: u32 = 3;
pub const TIMEOUT: u32 = 4;
pub const CANCELLED: u32 = 5;
pub const VISIBLE: u32 = 1;
pub const HIDDEN: u32 = 2;
pub const AX_VALID: u32 = 4;
pub const CG_VALID: u32 = 8;
pub const INPUT_SAFE: u32 = 16;
pub const MEMBERSHIP_VALID: u32 = 32;
pub const HEALTHY: u32 = 64;
pub const OWNED: u32 = 128;
pub const PROBE_RESTORED: u32 = 256;
pub const PROBE_CLOSED: u32 = 512;
pub const PROBE_SPACE_DESTROYED: u32 = 1024;
pub const CORNER_RECOVERY_FRAME: u32 = 2048;
pub const PROBE_CLEAN_FLAGS: u32 = PROBE_RESTORED | PROBE_CLOSED | PROBE_SPACE_DESTROYED;
pub const TRIAL_CLASSIC: u32 = 1 << 16;
pub const CORNER_BOTTOM_SITES_ONLY: u32 = 1 << 17;
pub const CORNER_RETURN_MEASURED: u32 = 1 << 18;
/// Only RELEASE_SPACES after the Host positively observes the signed system overview.
pub const SPACES_OVERVIEW_RETURN: u32 = 1 << 19;
#[repr(C)]
#[derive(Debug, Default, Clone, Copy, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}
impl Rect {
    pub fn valid(self) -> bool {
        [
            self.x,
            self.y,
            self.width,
            self.height,
            self.x + self.width,
            self.y + self.height,
        ]
        .iter()
        .all(|x| x.is_finite())
            && self.width > 0.0
            && self.height > 0.0
    }
}
#[repr(C)]
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct Process {
    pub pid: i32,
    pub reserved: u32,
    pub birth: u64,
}
#[repr(C)]
#[derive(Clone, Copy)]
pub struct Config {
    pub size: u32,
    pub version: u32,
    pub mode: u32,
    pub process_count: u32,
    pub processes: [Process; 2],
}
#[repr(C)]
#[derive(Default, Debug, Clone, Copy, PartialEq)]
pub struct Request {
    pub size: u32,
    pub version: u32,
    pub backend: u32,
    pub operation: u32,
    pub flags: u32,
    pub timeout_ms: u32,
    pub intent: [u8; 16],
    pub group: [u8; 16],
    pub display: [u8; 16],
    pub native_space: [u8; 16],
    pub member: [u8; 16],
    pub lifetime: [u8; 16],
    pub generation: [u8; 16],
    pub pid: i32,
    pub window: u32,
    pub birth: u64,
    pub native_id: u64,
    pub epoch: u64,
    pub frame: Rect,
    pub target: Rect,
}
#[derive(Debug, Clone, Copy)]
pub struct MinimizedSibling {
    pub request: Request,
    pub hid: [u32; 5],
}
impl Request {
    pub fn names_held_minimization_peer(&self, other: &Request) -> bool {
        self.valid() && other.valid() && self.backend == SPACES && other.backend == SPACES &&
            self.operation == HIDE_MINIMIZED && other.operation == HIDE_MINIMIZED &&
            self.epoch == other.epoch && self.intent == other.intent && self.generation == other.generation &&
            self.native_space == other.native_space && self.display == other.display && self.native_id != other.native_id &&
            self.pid == other.pid && self.birth == other.birth && self.window != other.window &&
            self.member != other.member && self.lifetime != other.lifetime && self.group != other.group &&
            self.timeout_ms == other.timeout_ms && self.target == Rect::default() && other.target == Rect::default()
    }
    pub fn names_minimized_sibling(&self, other: &Request) -> bool {
        self.valid() && other.valid() && self.backend == SPACES && self.operation == HIDE_MINIMIZED
            && other.backend == SPACES && other.operation == READBACK && other.flags == 0
            && self.intent == other.intent && self.epoch == other.epoch && self.timeout_ms == other.timeout_ms
            && self.native_id == other.native_id && self.display == other.display && self.native_space == other.native_space
            && self.pid == other.pid && self.birth == other.birth && self.generation == other.generation
            && self.window != other.window && self.member != other.member && self.lifetime != other.lifetime
            && other.frame.valid() && other.target == Rect::default()
    }
    pub fn writes(&self) -> bool {
        matches!(
            self.operation,
            HIDE | SHOW | RESTORE | TRIAL | LAUNCH | CLEAN_LAUNCH | RELEASE_SPACES | HIDE_MINIMIZED
        )
    }
    pub fn valid(&self) -> bool {
        if !matches!(self.backend, CORNER | SPACES)
            || !(PROBE..=HIDE_MINIMIZED).contains(&self.operation)
            || self.intent == [0; 16]
            || self.epoch == 0
            || !(1..=10_000).contains(&self.timeout_ms)
        {
            return false;
        }
        if self.operation == HIDE_MINIMIZED && self.backend != SPACES { return false; }
        if self.flags != 0
            && !(self.backend == SPACES && self.operation == TRIAL && self.flags == TRIAL_CLASSIC)
            && !(self.backend == SPACES && self.operation == RELEASE_SPACES && self.flags == SPACES_OVERVIEW_RETURN)
            && !(self.backend == CORNER && self.operation == CORNER_RETIREMENT_SURFACE && self.flags == CORNER_BOTTOM_SITES_ONLY)
            && !(self.backend == CORNER && self.operation == RESTORE && self.flags == CORNER_RETURN_MEASURED)
        {
            return false;
        }
        if matches!(self.operation, PROBE | HEALTH) {
            return true;
        }
        if self.flags == CORNER_RETURN_MEASURED && (!self.target.valid() || self.frame == self.target) {
            return false;
        }
        if matches!(self.operation, CORNER_DISPLAY_MATERIAL | CORNER_RETIREMENT_SURFACE) {
            return self.backend == CORNER && self.display != [0; 16] && self.native_space != [0; 16]
                && self.native_id > 0 && self.pid == 0 && self.window == 0 && self.birth == 0
                && self.frame == Rect::default() && self.target == Rect::default()
                && [self.group, self.member, self.lifetime, self.generation].iter().all(|id| *id == [0; 16]);
        }
        if matches!(self.operation, LAUNCH | CLEAN_LAUNCH | CORNER_PARK_ACCESS | RELEASE_SPACES) {
            let backend = if self.operation == CORNER_PARK_ACCESS { CORNER } else { SPACES };
            return self.backend == backend
                && (self.flags == 0 || (self.operation == RELEASE_SPACES && self.flags == SPACES_OVERVIEW_RETURN))
                && self.pid == 0
                && self.window == 0
                && self.birth == 0
                && self.native_id == 0
                && self.frame == Rect::default()
                && self.target == Rect::default()
                && [
                    self.group,
                    self.display,
                    self.native_space,
                    self.member,
                    self.lifetime,
                    self.generation,
                ]
                .iter()
                .all(|id| *id == [0; 16]);
        }
        self.pid > 0
            && self.birth > 0
            && self.window > 0
            && self.native_id != 0
            && self.frame.valid()
            && [
                self.group,
                self.display,
                self.native_space,
                self.member,
                self.lifetime,
                self.generation,
            ]
            .iter()
            .all(|id| *id != [0; 16])
    }
}
#[derive(Clone)]
pub struct Control {
    pub(crate) ticket: u64,
    pub(crate) minimized_origin_input: Option<[u32; 5]>,
    pub(crate) original_held_peer: Option<Request>,
    pub(crate) epoch: Arc<AtomicU64>,
    pub(crate) expected: u64,
    pub(crate) cancelled: Arc<AtomicBool>,
    pub(crate) deadline: Instant,
    pub(crate) write: bool,
    pub(crate) spaces_route: Option<u32>,
    pub(crate) corner_input_check: bool,
    pub(crate) guardian: Option<Arc<GuardianPeer>>,
}
impl Control {
    pub fn guard(&self) -> Result<(), u32> {
        if self.cancelled.load(Ordering::Acquire)
            || self.epoch.load(Ordering::Acquire) != self.expected
        {
            Err(CANCELLED)
        } else if Instant::now() >= self.deadline {
            Err(TIMEOUT)
        } else {
            Ok(())
        }
    }
    pub fn may_write(&self) -> bool {
        self.write && self.guard().is_ok() && self.guardian.as_ref().is_none_or(|peer| peer.live())
    }
    pub fn approved_spaces_route(&self) -> Option<u32> {
        self.spaces_route.filter(|_| self.may_write())
    }
    pub fn may_check_corner_input(&self) -> bool {
        self.corner_input_check && self.guard().is_ok()
    }
}
/// A positively measured native endpoint of this particular original op14.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct MinimizedHandoffEndpoint {
    kind: u32,
    pid: i32,
    birth: u64,
    number: u32,
    reserved: u32,
}
impl MinimizedHandoffEndpoint {
    pub fn window(pid: i32, birth: u64, number: u32) -> Self {
        Self { kind: 1, pid, birth, number, reserved: 0 }
    }
    pub fn finder_desktop(pid: i32, birth: u64) -> Self {
        Self { kind: 2, pid, birth, number: 0, reserved: 0 }
    }
    pub(crate) fn window_identity(self) -> Option<(i32, u64, u32)> {
        (self.kind == 1).then_some((self.pid, self.birth, self.number))
    }
    pub fn accepts(&self, original: &Request) -> bool {
        self.pid > 1 && self.pid != original.pid && self.birth != 0 && self.reserved == 0 &&
            ((self.kind == 1 && self.number != 0 && self.number != original.window) ||
             (self.kind == 2 && self.number == 0))
    }
}
#[derive(Clone, Copy, Default, Debug)]
pub struct Outcome {
    pub minimization_handoff: Option<MinimizedHandoffEndpoint>,
    pub status: u32,
    pub flags: u32,
    pub detail: u32,
    pub owned: u32,
    pub native_id: u64,
    pub frame: Rect,
}
impl Outcome {
    pub fn new(status: u32) -> Self {
        Self {
            status,
            ..Self::default()
        }
    }

    /// A late read may identify what the Guardian can independently restore. It cannot
    /// certify isolation after the intent that requested the park has been withdrawn.
    pub fn only_for_corner_recovery(self, home: u64, reason: u32) -> Self {
        let identity = AX_VALID | CG_VALID | MEMBERSHIP_VALID | OWNED;
        let measured = (self.status == UNKNOWN && self.flags == identity | CORNER_RECOVERY_FRAME)
            || (self.status == PASS && self.flags == identity | HIDDEN | INPUT_SAFE);
        if measured && (1..=32).contains(&self.owned) && home != 0 && self.native_id == home && self.frame.valid() {
            return Self { status: UNKNOWN, detail: reason, flags: identity | CORNER_RECOVERY_FRAME, ..self };
        }
        Self { status: UNKNOWN, detail: reason, flags: self.flags & OWNED, owned: self.owned, ..Default::default() }
    }
}
pub trait WindowEngine {
    fn execute(&mut self, request: &Request, control: &Control) -> Outcome;
    fn execute_with_sibling(&mut self, _original: &Request, _sibling: &MinimizedSibling, _control: &Control) -> Outcome {
        Outcome::new(UNSUPPORTED)
    }
    fn tick(&mut self) {}
}
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Receipt {
    pub size: u32,
    pub version: u32,
    pub status: u32,
    pub flags: u32,
    pub detail: u32,
    pub owned: u32,
    pub native_id: u64,
    pub epoch: u64,
    pub elapsed_ns: u64,
    pub intent: [u8; 16],
    pub frame: Rect,
}
