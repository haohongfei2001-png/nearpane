use crate::contract::*;
use std::{
    collections::{HashMap, HashSet},
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{
        Arc, Mutex, MutexGuard, OnceLock,
        atomic::{AtomicBool, AtomicU64, Ordering},
        mpsc,
    },
    thread,
    time::{Duration, Instant},
};

pub const OK: u32 = 0;
pub const INVALID: u32 = 1;
pub const INCOMPATIBLE: u32 = 2;
pub const CLOSED: u32 = 3;
pub const BUSY: u32 = 4;
pub const PENDING: u32 = 5;
pub const NO_TICKET: u32 = 6;
pub const INTERNAL: u32 = 7;
const LIMIT: usize = 32;
const ACQUISITION_EPOCH: u64 = 1;
const CORNER_READBACK_GRACE: Duration = Duration::from_millis(500);
const INTERRUPTED_CORNER_PARK: u32 = 51;

#[cfg(all(target_os = "macos", feature = "spaces"))]
mod operation_qos {
    use std::ffi::c_void;

    // Public Darwin qos_class_t values. A Rust pthread does not acquire the
    // submitting GCD queue's QoS; set it on the thread doing the native reads,
    // moves and short confirmation waits, only for the duration of that job.
    const USER_INITIATED: u32 = 0x19;
    unsafe extern "C" {
        fn pthread_self() -> *mut c_void;
        fn pthread_get_qos_class_np(thread: *mut c_void, qos: *mut u32, relative: *mut i32) -> i32;
        fn pthread_set_qos_class_self_np(qos: u32, relative: i32) -> i32;
    }

    fn current() -> Option<(u32, i32)> {
        let (mut qos, mut relative) = (0, 0);
        let status = unsafe { pthread_get_qos_class_np(pthread_self(), &mut qos, &mut relative) };
        (status == 0 && qos != 0).then_some((qos, relative))
    }

    pub(super) struct Scoped(Option<(u32, i32)>);
    impl Scoped {
        pub(super) fn enter() -> Self {
            let original = current().filter(|(qos, _)| *qos < USER_INITIATED);
            if original.is_some()
                && unsafe { pthread_set_qos_class_self_np(USER_INITIATED, 0) } == 0
            {
                Self(original)
            } else {
                // Scheduling is an optimization, never another admission gate.
                Self(None)
            }
        }
    }
    impl Drop for Scoped {
        fn drop(&mut self) {
            if let Some((qos, relative)) = self.0.take() {
                unsafe { pthread_set_qos_class_self_np(qos, relative); }
            }
        }
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        #[test]
        fn spaces_job_qos_restores_class_and_relative_on_return_error_and_unwind() {
            // A disposable pthread keeps the test independent of the runner's
            // QoS and never touches a window, Space, or another thread.
            std::thread::spawn(|| {
                let original = current().expect("pthread QoS");
                let base = (0x11, -1); // QOS_CLASS_UTILITY, nondefault relative priority.
                assert_eq!(unsafe { pthread_set_qos_class_self_np(base.0, base.1) }, 0);
                assert_eq!(current(), Some(base));
                {
                    let _scope = Scoped::enter();
                    assert_eq!(current(), Some((USER_INITIATED, 0)));
                }
                assert_eq!(current(), Some(base));

                let error: Result<(), ()> = (|| {
                    let _scope = Scoped::enter();
                    assert_eq!(current(), Some((USER_INITIATED, 0)));
                    Err(())
                })();
                assert!(error.is_err());
                assert_eq!(current(), Some(base));

                let unwind = std::panic::catch_unwind(|| {
                    let _scope = Scoped::enter();
                    assert_eq!(current(), Some((USER_INITIATED, 0)));
                    panic!("backend unwind");
                });
                assert!(unwind.is_err());
                assert_eq!(current(), Some(base));

                let already_initiated = (USER_INITIATED, -1);
                assert_eq!(unsafe { pthread_set_qos_class_self_np(already_initiated.0, already_initiated.1) }, 0);
                {
                    let _scope = Scoped::enter();
                    assert_eq!(current(), Some(already_initiated));
                }
                assert_eq!(current(), Some(already_initiated));
                assert_eq!(unsafe { pthread_set_qos_class_self_np(original.0, original.1) }, 0);
            }).join().expect("QoS lifecycle test");
        }
    }
}

fn qualified_write(grant: Option<crate::Grant>, r: &Request) -> bool {
    if r.backend != CORNER || !grant.is_some_and(|g| g.backend == CORNER) {
        return false;
    }
    match r.operation {
        HIDE | SHOW => r.epoch == ACQUISITION_EPOCH,
        RESTORE => true,
        _ => false,
    }
}
pub fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}
pub fn next(id: &AtomicU64) -> Result<u64, u32> {
    id.fetch_update(Ordering::AcqRel, Ordering::Acquire, |v| v.checked_add(1))
        .map_err(|_| INTERNAL)
}
#[cfg(all(target_os = "macos", feature = "isolated-fixtures"))]
unsafe extern "C" {
    fn np_is_enrolled_fixture(pid: i32, birth: u64) -> bool;
}
fn trusted(_p: Process) -> bool {
    #[cfg(all(target_os = "macos", feature = "isolated-fixtures"))]
    {
        return unsafe { np_is_enrolled_fixture(_p.pid, _p.birth) };
    }
    #[allow(unreachable_code)]
    false
}
impl Config {
    pub fn valid(&self) -> bool {
        if self.mode == SPACES_CANDIDATE {
            return cfg!(feature = "spaces") && self.process_count == 0
                && self.processes == [Process::default(); 2];
        }
        if self.mode == 0 {
            return self.process_count == 0 && self.processes == [Process::default(); 2];
        }
        if self.mode != 1
            || !cfg!(feature = "isolated-fixtures")
            || !(1..=2).contains(&self.process_count)
        {
            return false;
        }
        let (enrolled, unused) = self.processes.split_at(self.process_count as usize);
        enrolled
            .iter()
            .all(|p| p.pid > 0 && p.birth > 0 && p.reserved == 0 && trusted(*p))
            && (enrolled.len() != 2 || enrolled[0].pid != enrolled[1].pid)
            && unused.iter().all(|p| *p == Process::default())
    }
    fn allows(&self, r: &Request) -> bool {
        if self.mode == SPACES_CANDIDATE {
            return self.valid() && r.backend == SPACES
                && match r.operation {
                    LAUNCH | HIDE | SHOW | HIDE_MINIMIZED => r.epoch == ACQUISITION_EPOCH,
                    RESTORE | CLEAN_LAUNCH | RELEASE_SPACES => true,
                    _ => false,
                };
        }
        // Legacy isolated research mode retains its per-process enrollment.
        self.mode == 1
            && self.processes[..self.process_count as usize]
                .iter()
                .any(|p| p.pid == r.pid && p.birth == r.birth && trusted(*p))
    }
}
struct Ticket {
    cancelled: Arc<AtomicBool>,
    hide_publication: Option<Arc<OnceLock<()>>>,
    result: Option<Receipt>,
    handoff: Option<MinimizedHandoffEndpoint>,
    request: Request,
    began: Instant,
    may_have_dispatched: bool,
    readback_until: Option<Instant>,
}
#[derive(Hash, Eq, PartialEq)]
struct Lease {
    backend: u32,
    group: [u8; 16],
    generation: [u8; 16],
    member: [u8; 16],
    lifetime: [u8; 16],
    display: [u8; 16],
    native_space: [u8; 16],
    native_id: u64,
    pid: i32,
    birth: u64,
    window: u32,
}
impl From<&Request> for Lease {
    fn from(r: &Request) -> Self {
        Self {
            backend: r.backend,
            group: r.group,
            generation: r.generation,
            member: r.member,
            lifetime: r.lifetime,
            display: r.display,
            native_space: r.native_space,
            native_id: r.native_id,
            pid: r.pid,
            birth: r.birth,
            window: r.window,
        }
    }
}
#[derive(Default)]
struct State {
    tickets: HashMap<u64, Ticket>,
    // Qualified Corner only. An accepted or withdrawn HIDE stays spent even after its ticket is polled.
    corner_hides: Option<HashSet<[u8; 16]>>,
    owner: Option<u32>,
    unresolved: HashSet<Lease>,
    health_lost: bool,
    running: Option<u64>,
    closed: bool,
}
impl State {
    fn unused_hide(&mut self, intent: [u8; 16]) -> Result<(), u32> {
        let spent = self.corner_hides.as_mut().ok_or(INCOMPATIBLE)?;
        if spent.contains(&intent) {
            return Err(BUSY);
        }
        spent.try_reserve(1).map_err(|_| BUSY)
    }
    fn can_run_probe(&self, r: &Request) -> bool {
        match r.operation {
            LAUNCH => self.owner.is_none(),
            RESTORE if r.epoch != ACQUISITION_EPOCH => self.owner == Some(r.backend),
            // The backend also proves the no-panel/no-space case following a pre-dispatch denial.
            CLEAN_LAUNCH => self.owner.is_none() || self.unresolved.contains(&Lease::from(r)),
            _ => true,
        }
    }
    fn record_write(&mut self, request: &Request, mut result: Outcome) -> Outcome {
        let lease = Lease::from(request);
        if request.backend == SPACES && request.operation == RELEASE_SPACES
            && result.status == PASS && result.owned == 0 && result.flags & OWNED == 0 {
            self.unresolved.clear();
            self.owner = None;
            self.health_lost = false;
            return result;
        }
        let restoring = matches!(request.operation, RESTORE | SHOW);
        let visible = VISIBLE | AX_VALID | CG_VALID | MEMBERSHIP_VALID;
        // Spaces reports aggregate session ownership: another group's hidden
        // member can remain owned after this exact window was returned home.
        // Corner's OWNED flag still forbids treating its target as released.
        let forbidden = HIDDEN | if request.backend == SPACES { 0 } else { OWNED };
        let ownership_consistent = request.backend != SPACES ||
            (result.flags & OWNED != 0) == (result.owned > 0);
        if restoring
            && result.status == PASS
            && (request.native_id == 0
                || result.native_id != request.native_id
                || result.flags & (visible | forbidden) != visible
                || !ownership_consistent)
        {
            result.status = UNKNOWN;
        }
        let canary = matches!(request.operation, LAUNCH | CLEAN_LAUNCH);
        if canary
            && result.status == PASS
            && result.owned == 0
            && result.flags & (PROBE_CLEAN_FLAGS | MEMBERSHIP_VALID | OWNED | HIDDEN)
                == PROBE_CLEAN_FLAGS | MEMBERSHIP_VALID
        {
            self.unresolved.remove(&lease);
            // Canary cleanup never releases another window's owner or its unknown leases.
            if request.operation == CLEAN_LAUNCH && self.unresolved.is_empty() {
                self.owner = None;
                self.health_lost = false;
            }
            return result;
        }
        if result.owned > 0 || result.flags & OWNED != 0 || result.status == UNKNOWN {
            self.owner = Some(request.backend);
        }
        if result.status == UNKNOWN || (canary && (result.owned != 0 || result.flags & OWNED != 0))
        {
            self.unresolved.insert(lease);
            return result;
        }
        if restoring && result.status == PASS {
            self.unresolved.remove(&lease);
            if result.owned == 0 && self.unresolved.is_empty() {
                self.owner = None;
                self.health_lost = false;
            }
        }
        result
    }
    fn finish_job(
        &mut self,
        id: u64,
        r: Request,
        control: &Control,
        may_enter: bool,
        mut result: Outcome,
        elapsed: Duration,
    ) {
        self.running = None;
        // Poll can already have consumed a timeout or a revoked ticket. Serialize the final
        // epoch/deadline check with that terminal publication and the ownership update.
        let interrupted = control.guard().err();
        let lost_guardian = may_enter && control.guardian.as_ref().is_some_and(|peer| !peer.live());
        if interrupted.is_some() || lost_guardian {
            if may_enter && r.backend == CORNER && r.operation == HIDE {
                let reason = if result.detail == 0 { INTERRUPTED_CORNER_PARK } else { result.detail };
                result = result.only_for_corner_recovery(r.native_id, reason);
            } else {
                result.status = if may_enter { UNKNOWN } else { interrupted.unwrap_or(UNKNOWN) };
            }
        }
        if may_enter {
            result = self.record_write(&r, result);
        }
        if let Some(t) = self.tickets.get_mut(&id) {
            t.result = Some(terminal(r, result, elapsed));
            if may_enter && control.minimized_origin_input.is_some() && control.ticket == id &&
                interrupted.is_none() && !lost_guardian && r.operation == HIDE_MINIMIZED && r.backend == SPACES &&
                result.status == PASS && result.flags & (OWNED | HIDDEN) == OWNED | HIDDEN &&
                result.flags & VISIBLE == 0 && result.owned > 0 && result.native_id != 0 && result.native_id != r.native_id {
                t.handoff = result.minimization_handoff.filter(|endpoint| endpoint.accepts(&r));
            }
            // The worker's provisional HIDDEN read can still be downgraded above.
            // A consumed ticket cannot promote the retained window to ordinary SHOW/RESTORE either.
            let hidden = HIDDEN | AX_VALID | CG_VALID | INPUT_SAFE | MEMBERSHIP_VALID | OWNED;
            if let Some(publication) = &t.hide_publication
                && may_enter && r.backend == CORNER && r.operation == HIDE
                && result.status == PASS && result.flags == hidden && (1..=32).contains(&result.owned)
                && r.native_id > 0 && result.native_id == r.native_id && result.frame.valid() && result.frame != r.frame
                && (r.target == Rect::default() || r.target == result.frame)
            {
                let _ = publication.set(());
            }
        }
    }
}
struct Job {
    id: u64,
    origin_input: Option<[u32;5]>,
    original_held_peer: Option<Request>,
    sibling: Option<MinimizedSibling>,
    r: Request,
    began: Instant,
    cancelled: Arc<AtomicBool>,
    guardian: Option<Arc<GuardianPeer>>,
}
pub struct Session {
    tx: mpsc::SyncSender<Job>,
    state: Arc<Mutex<State>>,
    pub epoch: Arc<AtomicU64>,
    sequence: AtomicU64,
}
struct Backends {
    #[cfg(feature = "corner")]
    corner: crate::corner::Corner,
    #[cfg(feature = "spaces")]
    spaces: crate::spaces::Spaces,
}
impl Backends {
    fn new() -> Self {
        Self {
            #[cfg(feature = "corner")]
            corner: Default::default(),
            #[cfg(feature = "spaces")]
            spaces: Default::default(),
        }
    }
    fn get(&mut self, backend: u32) -> Option<&mut dyn WindowEngine> {
        match backend {
            #[cfg(feature = "corner")]
            CORNER => Some(&mut self.corner),
            #[cfg(feature = "spaces")]
            SPACES => Some(&mut self.spaces),
            _ => None,
        }
    }
}
#[cfg(target_os = "macos")]
fn pump_run_loop() {
    use std::ffi::c_void;
    unsafe extern "C" {
        static kCFRunLoopDefaultMode: *const c_void;
        fn CFRunLoopRunInMode(mode: *const c_void, seconds: f64, once: u8) -> i32;
    }
    unsafe {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.0, 1);
    }
}
#[cfg(not(target_os = "macos"))]
fn pump_run_loop() {}

fn receive_owned_job<T>(rx: &mpsc::Receiver<T>, owner: u32, mut tick: impl FnMut())
    -> Result<T, mpsc::RecvTimeoutError> {
    // Corner refreshes its input tap and masking sheets before commands.
    // Spaces' tick is passive health only; queued work brings its own proofs.
    if owner != SPACES { tick(); }
    let result = rx.recv_timeout(Duration::from_millis(32));
    if owner == SPACES && matches!(result, Err(mpsc::RecvTimeoutError::Timeout)) { tick(); }
    result
}

impl Session {
    pub(super) fn create(config: Config, qualified: Option<crate::Grant>) -> Result<Self, u32> {
        let state = Arc::new(Mutex::new(State {
            corner_hides: qualified
                .filter(|g| g.backend == CORNER)
                .map(|_| HashSet::new()),
            ..Default::default()
        }));
        let epoch = Arc::new(AtomicU64::new(ACQUISITION_EPOCH));
        let (tx, rx) = mpsc::sync_channel(LIMIT);
        let shared = state.clone();
        let live_epoch = epoch.clone();
        thread::Builder::new()
            .name("Nearpane.WindowEngine".into())
            .spawn(move || {
                let mut backends = Backends::new();
                #[cfg(feature = "spaces")]
                if config.mode == SPACES_CANDIDATE { backends.spaces = crate::spaces::Spaces::candidate(); }
                loop {
                    let owner = lock(&shared).owner;
                    let job = if let Some(owner) = owner {
                        pump_run_loop();
                        match receive_owned_job(&rx, owner, || {
                            if let Some(b) = backends.get(owner) {
                                if catch_unwind(AssertUnwindSafe(|| b.tick())).is_err() {
                                    lock(&shared).health_lost = true;
                                }
                            }
                        }) {
                            Ok(job) => job,
                            Err(mpsc::RecvTimeoutError::Timeout) => continue,
                            Err(_) => break,
                        }
                    } else {
                        match rx.recv() {
                            Ok(job) => job,
                            Err(_) => break,
                        }
                    };
                    process(&config, qualified, &shared, &live_epoch, &mut backends, job);
                }
            })
            .map_err(|_| INTERNAL)?;
        Ok(Self {
            tx,
            state,
            epoch,
            sequence: AtomicU64::new(1),
        })
    }
    pub fn submit(&self, r: Request) -> Result<u64, u32> {
        self.enqueue(r, None, None, None, None)
    }
    pub fn submit_with_sibling(&self, r: Request, sibling: MinimizedSibling) -> Result<u64, u32> {
        if !r.names_minimized_sibling(&sibling.request) { return Err(INVALID); }
        self.enqueue(r, None, Some(sibling), None, None)
    }
    pub fn submit_with_original_input(&self, r: Request, hid: [u32; 5]) -> Result<u64, u32> {
        if r.operation != HIDE_MINIMIZED || r.backend != SPACES { return Err(INVALID); }
        self.enqueue(r, None, None, Some(hid), None)
    }
    pub fn submit_with_held_peer(&self, r: Request, held: Request, hid: [u32;5]) -> Result<u64,u32> {
        if !r.names_held_minimization_peer(&held) { return Err(INVALID); }
        self.enqueue(r,None,None,Some(hid),Some(held))
    }
    pub fn submit_corner_hide(&self, r: Request, child: i32, birth: u64, writer: i32) -> Result<u64, u32> {
        if !r.valid() || r.backend != CORNER || r.operation != HIDE || child <= 1 || birth == 0 {
            return Err(INVALID);
        }
        if writer < 0 || lock(&self.state).corner_hides.is_none() || r.epoch != ACQUISITION_EPOCH {
            return Err(INCOMPATIBLE);
        }
        let peer = GuardianPeer::open(child, birth, writer).ok_or(INCOMPATIBLE)?;
        self.enqueue(r, Some(Arc::new(peer)), None, None, None)
    }
    fn enqueue(&self, r: Request, guardian: Option<Arc<GuardianPeer>>, sibling: Option<MinimizedSibling>, origin_input: Option<[u32;5]>, original_held_peer: Option<Request>) -> Result<u64, u32> {
        if !r.valid() || r.epoch != self.epoch.load(Ordering::Acquire) {
            return Err(INVALID);
        }
        let mut s = lock(&self.state);
        if s.closed {
            return Err(CLOSED);
        }
        if s.tickets.len() >= LIMIT {
            return Err(BUSY);
        }
        let track = r.backend == CORNER && r.operation == HIDE && s.corner_hides.is_some();
        if track {
            s.unused_hide(r.intent)?;
        }
        let id = next(&self.sequence)?;
        let cancelled = Arc::new(AtomicBool::new(false));
        let began = Instant::now();
        s.tickets.insert(
            id,
            Ticket {
                cancelled: cancelled.clone(),
                hide_publication: guardian.as_ref().map(|peer| peer.hide_publication().clone()),
                result: None,
                handoff: None,
                request: r,
                began,
                may_have_dispatched: false,
                readback_until: None,
            },
        );
        if let Err(error) = self.tx.try_send(Job {
            id, sibling, origin_input, original_held_peer,
            r,
            began,
            cancelled,
            guardian,
        }) {
            s.tickets.remove(&id);
            return Err(match error {
                mpsc::TrySendError::Full(_) => BUSY,
                mpsc::TrySendError::Disconnected(_) => CLOSED,
            });
        }
        if track {
            s.corner_hides.as_mut().unwrap().insert(r.intent);
        }
        Ok(id)
    }
    /// An exclusion on the original handle, never permission to write on the replacement epoch.
    pub fn fence_unsubmitted_corner_hide(&self, r: Request) -> Result<(), u32> {
        if !r.valid()
            || r.pid <= 1
            || r.backend != CORNER
            || r.operation != HIDE
            || r.epoch != ACQUISITION_EPOCH
        {
            return Err(INVALID);
        }
        let mut s = lock(&self.state);
        if s.closed {
            return Err(CLOSED);
        }
        s.unused_hide(r.intent)?;
        s.corner_hides.as_mut().unwrap().insert(r.intent);
        Ok(())
    }
    pub fn poll(&self, id: u64) -> Result<Receipt, u32> {
        self.poll_with_handoff(id, None).map(|(receipt, _)| receipt)
    }
    pub fn poll_with_handoff(&self, id: u64, original: Option<&Request>) -> Result<(Receipt, Option<MinimizedHandoffEndpoint>), u32> {
        let mut s = lock(&self.state);
        let active_corner = s.running == Some(id) && s.corner_hides.is_some();
        let t = s.tickets.get_mut(&id).ok_or(NO_TICKET)?;
        if original.is_some_and(|r| r.operation != HIDE_MINIMIZED || r.backend != SPACES || *r != t.request) {
            return Err(INVALID);
        }
        let handoff = t.handoff.filter(|_| original.is_some() && !t.cancelled.load(Ordering::Acquire) &&
            t.request.epoch == self.epoch.load(Ordering::Acquire) &&
            t.began.elapsed() < Duration::from_millis(t.request.timeout_ms.into()));
        let r = if let Some(r) = t.result {
            r
        } else {
            let request = t.request;
            let elapsed = t.began.elapsed();
            let revoked = t.cancelled.load(Ordering::Acquire)
                || self.epoch.load(Ordering::Acquire) != request.epoch;
            if !revoked && elapsed < Duration::from_millis(request.timeout_ms.into()) {
                return Err(PENDING);
            }
            t.cancelled.store(true, Ordering::Release);
            if active_corner && t.may_have_dispatched && request.backend == CORNER && request.operation == HIDE {
                // Revoke new effects immediately. Give the in-flight AX setter a bounded
                // interval to return its measured postimage to the original Guardian.
                let now = Instant::now();
                let deadline = t.began + Duration::from_millis(request.timeout_ms.into());
                let until = t.readback_until.get_or_insert(now.min(deadline) + CORNER_READBACK_GRACE);
                if now < *until {
                    return Err(PENDING);
                }
            }
            let status = if t.may_have_dispatched {
                UNKNOWN
            } else if revoked {
                CANCELLED
            } else {
                TIMEOUT
            };
            let outcome = Outcome::new(status);
            if t.may_have_dispatched {
                s.record_write(&request, outcome);
            }
            terminal(request, outcome, elapsed)
        };
        s.tickets.remove(&id);
        Ok((r, handoff))
    }
    pub fn cancel(&self, id: u64) -> Result<(), u32> {
        let s = lock(&self.state);
        let t = s.tickets.get(&id).ok_or(NO_TICKET)?;
        t.cancelled.store(true, Ordering::Release);
        Ok(())
    }
    pub fn close(&self) -> Result<(), u32> {
        let mut s = lock(&self.state);
        if !s.tickets.is_empty()
            || s.running.is_some()
            || s.owner.is_some()
            || !s.unresolved.is_empty()
            || s.health_lost
        {
            return Err(BUSY);
        }
        s.closed = true;
        Ok(())
    }
}
fn process(
    config: &Config,
    qualified: Option<crate::Grant>,
    shared: &Mutex<State>,
    epoch: &Arc<AtomicU64>,
    backends: &mut Backends,
    job: Job,
) {
    let r = job.r;
    let control = Control {
        original_held_peer: job.original_held_peer, minimized_origin_input: job.origin_input,
        ticket: job.id,
        epoch: epoch.clone(),
        expected: r.epoch,
        cancelled: job.cancelled,
        deadline: job.began + Duration::from_millis(r.timeout_ms as u64),
        write: r.writes()
            && (config.allows(&r) || qualified_write(qualified, &r))
            && !(qualified.is_some() && r.operation == HIDE && job.guardian.is_none()),
        guardian: job.guardian,
        // Candidate initialization is explicitly bridged; this is not release evidence.
        spaces_route: (config.mode == SPACES_CANDIDATE && r.backend == SPACES).then_some(2),
        corner_input_check: r.operation == HEALTH
            && r.backend == CORNER
            && ((r.epoch == ACQUISITION_EPOCH && qualified.is_some_and(|g| g.backend == CORNER))
                || (config.mode == 1 && config.valid() && (r.pid == 0 || config.allows(&r)))),
    };
    let may_enter = {
        let mut s = lock(shared);
        let allowed = r.writes()
            && control.may_write()
            && s.owner.is_none_or(|b| b == r.backend)
            && ((s.unresolved.is_empty() && !s.health_lost)
                || matches!(r.operation, RESTORE | CLEAN_LAUNCH | RELEASE_SPACES))
            && s.can_run_probe(&r);
        let Some(ticket) = s.tickets.get_mut(&job.id) else {
            return;
        };
        ticket.may_have_dispatched = allowed;
        s.running = Some(job.id);
        allowed
    };
    let result = if let Err(e) = control.guard() {
        Outcome::new(e)
    } else if r.writes() && !may_enter {
        Outcome::new(UNSUPPORTED)
    } else if let Some(b) = backends.get(r.backend) {
        catch_unwind(AssertUnwindSafe(|| {
            #[cfg(all(target_os = "macos", feature = "spaces"))]
            let _qos = (r.backend == SPACES).then(operation_qos::Scoped::enter);
            match &job.sibling {
                Some(sibling) => b.execute_with_sibling(&r, sibling, &control),
                None => b.execute(&r, &control),
            }
        })).unwrap_or(Outcome::new(UNKNOWN))
    } else {
        Outcome::new(UNSUPPORTED)
    };
    lock(shared).finish_job(job.id, r, &control, may_enter, result, job.began.elapsed());
}
fn terminal(r: Request, result: Outcome, elapsed: Duration) -> Receipt {
    Receipt {
        size: size_of::<Receipt>() as u32,
        version: ABI,
        status: result.status,
        flags: result.flags,
        detail: result.detail,
        owned: result.owned,
        native_id: result.native_id,
        epoch: r.epoch,
        elapsed_ns: elapsed.as_nanos().min(u64::MAX as u128) as u64,
        intent: r.intent,
        frame: result.frame,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn queued_spaces_work_precedes_passive_health_but_corner_keeps_its_refresh() {
        for owner in [SPACES, CORNER] {
            let (tx, rx) = mpsc::sync_channel(1);
            let ticks = std::cell::Cell::new(0);
            let tick = || ticks.set(ticks.get() + 1);
            let front_ticks = if owner == CORNER { 1 } else { 0 };
            tx.send(7).unwrap();
            assert_eq!(receive_owned_job(&rx, owner, tick), Ok(7));
            assert_eq!(ticks.get(), front_ticks);
            let previous = ticks.get();
            assert_eq!(receive_owned_job(&rx, owner, tick), Err(mpsc::RecvTimeoutError::Timeout));
            assert_eq!(ticks.get(), previous + 1, "idle ownership still receives its health/refresh tick");
            drop(tx);
            assert_eq!(receive_owned_job(&rx, owner, tick), Err(mpsc::RecvTimeoutError::Disconnected));
            assert_eq!(ticks.get(), previous + 1 + front_ticks);
        }
    }

    #[cfg(feature = "spaces")]
    #[test]
    fn explicit_spaces_candidate_never_authorizes_corner_or_new_hides_after_revoke() {
        let config = Config { size: size_of::<Config>() as u32, version: ABI,
            mode: SPACES_CANDIDATE, process_count: 0, processes: [Process::default(); 2] };
        assert!(config.valid());
        for backend in [CORNER, SPACES] {
            for operation in [HIDE, HIDE_MINIMIZED, SHOW, LAUNCH, RESTORE, CLEAN_LAUNCH, RELEASE_SPACES, TRIAL] {
                for epoch in [1, 2] {
                    let request = Request { backend, operation, epoch, ..Default::default() };
                    let expected = backend == SPACES && (matches!(operation, RESTORE | CLEAN_LAUNCH | RELEASE_SPACES)
                        || (epoch == 1 && matches!(operation, HIDE | HIDE_MINIMIZED | SHOW | LAUNCH)));
                    assert_eq!(config.allows(&request), expected, "backend={backend}, operation={operation}, epoch={epoch}");
                }
            }
        }
    }

    #[test]
    fn only_a_confirmed_empty_spaces_release_clears_unresolved_session_ownership() {
        let request = Request { backend: SPACES, operation: RELEASE_SPACES, ..Default::default() };
        let mut state = State { owner: Some(SPACES), health_lost: true, ..Default::default() };
        state.unresolved.insert(Lease::from(&request));
        state.record_write(&request, Outcome { status: UNKNOWN, owned: 1, flags: OWNED, ..Default::default() });
        assert_eq!(state.owner, Some(SPACES));
        assert!(state.health_lost && !state.unresolved.is_empty());
        state.record_write(&request, Outcome { status: PASS, flags: MEMBERSHIP_VALID, ..Default::default() });
        assert_eq!(state.owner, None);
        assert!(!state.health_lost && state.unresolved.is_empty());
    }

    #[test]
    fn spaces_return_of_one_member_keeps_the_other_owned_without_downgrading_the_return() {
        let first = Request { backend: SPACES, operation: HIDE, native_id: 12, pid: 41, birth: 90,
            window: 53, member: [1; 16], lifetime: [2; 16], group: [3; 16], generation: [4; 16],
            display: [5; 16], native_space: [6; 16], ..Default::default() };
        let second = Request { window: 56, member: [7; 16], lifetime: [8; 16], group: [9; 16], ..first };
        let visible = Outcome { status: PASS, flags: VISIBLE | AX_VALID | CG_VALID | MEMBERSHIP_VALID,
            native_id: first.native_id, ..Default::default() };
        for prior in [PASS, UNKNOWN] {
            for operation in [SHOW, RESTORE] {
                let mut state = State::default();
                state.record_write(&first, Outcome { status: prior, flags: HIDDEN | OWNED, owned: 1, ..Default::default() });
                state.record_write(&second, Outcome { status: prior, flags: HIDDEN | OWNED, owned: 2, ..Default::default() });
                let returned = state.record_write(&Request { operation, ..first },
                    Outcome { flags: visible.flags | OWNED, owned: 1, ..visible });
                assert_eq!(returned.status, PASS, "a verified home return can coexist with another hidden member");
                assert_eq!(returned.owned, 1);
                assert_eq!(state.owner, Some(SPACES));
                assert!(!state.unresolved.contains(&Lease::from(&first)));
                assert_eq!(state.unresolved.contains(&Lease::from(&second)), prior == UNKNOWN);
                assert_eq!(state.record_write(&Request { operation: RESTORE, ..second }, visible).status, PASS);
                assert!(state.owner.is_none() && state.unresolved.is_empty());
            }
        }
        for inconsistent in [Outcome { flags: visible.flags | OWNED, owned: 0, ..visible },
                             Outcome { owned: 1, ..visible }] {
            let mut state = State::default();
            assert_eq!(state.record_write(&Request { operation: RESTORE, ..first }, inconsistent).status, UNKNOWN);
            assert!(state.unresolved.contains(&Lease::from(&first)));
        }
    }

    fn idle_corner_lane() -> (Session, mpsc::Receiver<Job>, Request) {
        // No worker or window system is involved. Tests drive the actual synchronized ticket entry points.
        let (tx, rx) = mpsc::sync_channel(LIMIT);
        let session = Session {
            tx,
            state: Arc::new(Mutex::new(State {
                corner_hides: Some(HashSet::new()),
                ..Default::default()
            })),
            epoch: Arc::new(AtomicU64::new(1)),
            sequence: AtomicU64::new(1),
        };
        let r = Request {
            backend: CORNER,
            operation: HIDE,
            intent: [1; 16],
            group: [2; 16],
            display: [3; 16],
            native_space: [4; 16],
            member: [5; 16],
            lifetime: [6; 16],
            generation: [7; 16],
            pid: 231,
            birth: 123,
            window: 41,
            native_id: 9,
            timeout_ms: 500,
            epoch: 1,
            frame: Rect {
                x: 5.,
                y: 9.,
                width: 640.,
                height: 380.,
            },
            ..Default::default()
        };
        (session, rx, r)
    }
    #[test]
    fn handoff_is_bound_to_the_original_minimized_ticket_and_input() {
        for mode in 0..9 {
            let (session, rx, mut r) = idle_corner_lane();
            r.backend = SPACES;
            r.operation = HIDE_MINIMIZED;
            let input = [2,3,7,8,10];
            let id = if mode == 2 { session.submit(r) } else { session.submit_with_original_input(r, input) }.unwrap();
            let job = rx.recv().unwrap();
            assert_eq!(job.origin_input, (mode != 2).then_some(input));
            let control = Control {
                ticket: id, original_held_peer: job.original_held_peer, minimized_origin_input: job.origin_input, epoch: session.epoch.clone(),
                expected: r.epoch, cancelled: job.cancelled, deadline: Instant::now() + Duration::from_secs(1),
                write: true, spaces_route: Some(2), corner_input_check: false, guardian: None,
            };
            let endpoint = match mode {
                1 => MinimizedHandoffEndpoint::finder_desktop(199, 222),
                3 => MinimizedHandoffEndpoint::window(r.pid, 222, 333),
                _ => MinimizedHandoffEndpoint::window(199, 222, 333),
            };
            let result = Outcome { status: if mode == 4 { UNKNOWN } else { PASS }, flags: HIDDEN | OWNED,
                owned: 1, native_id: 8, minimization_handoff: Some(endpoint), ..Default::default() };
            lock(&session.state).finish_job(id,r,&control,true,result,Duration::ZERO);
            let mut different = r; different.lifetime = [88;16];
            assert!(matches!(session.poll_with_handoff(id,Some(&different)),Err(INVALID)));
            if mode == 5 { session.cancel(id).unwrap(); }
            if mode == 6 { session.epoch.store(2,Ordering::Release); }
            if mode == 7 { lock(&session.state).tickets.get_mut(&id).unwrap().began -= Duration::from_secs(1); }
            let (_,published) = session.poll_with_handoff(id,(mode != 8).then_some(&r)).unwrap();
            assert_eq!(published,(mode <= 1).then_some(endpoint), "case {mode}");
            assert!(matches!(session.poll(id), Err(NO_TICKET)));
        }
        let (session,_,r) = idle_corner_lane();
        assert!(matches!(session.submit_with_original_input(r,[0;5]), Err(INVALID)));
    }
    #[test]
    fn qualified_hide_without_a_guardian_never_enters_the_backend() {
        let (session, rx, request) = idle_corner_lane();
        assert_eq!(session.submit_corner_hide(request, 0, 1, -1), Err(INVALID));
        assert_eq!(session.submit_corner_hide(request, 42, 0, -1), Err(INVALID));
        assert_eq!(
            session.submit_corner_hide(request, std::process::id() as i32, 1, -1),
            Err(INCOMPATIBLE)
        );
        let id = session.submit(request).unwrap();
        let read_only = Config {
            size: 48,
            version: ABI,
            mode: 0,
            process_count: 0,
            processes: [Process::default(); 2],
        };
        let grant = Some(crate::Grant {
            backend: CORNER,
            evidence: [1; 16],
        });
        process(
            &read_only,
            grant,
            &session.state,
            &session.epoch,
            &mut Backends::new(),
            rx.recv().unwrap(),
        );
        assert_eq!(session.poll(id).unwrap().status, UNSUPPORTED);
        let state = lock(&session.state);
        assert!(state.owner.is_none() && state.unresolved.is_empty());
    }
    #[test]
    fn withdrawal_and_ticket_admission_have_one_winner() {
        let (session, rx, r) = idle_corner_lane();
        let gate = std::sync::Barrier::new(2);
        let (submitted, withdrawn) = std::thread::scope(|t| {
            let submit = t.spawn(|| {
                gate.wait();
                session.submit(r)
            });
            gate.wait();
            let fence = session.fence_unsubmitted_corner_hide(r);
            (submit.join().unwrap(), fence)
        });
        assert_ne!(submitted.is_ok(), withdrawn.is_ok());
        assert_eq!(rx.try_recv().is_ok(), submitted.is_ok());
        assert_eq!(session.submit(r), Err(BUSY));
        assert_eq!(session.fence_unsubmitted_corner_hide(r), Err(BUSY));
    }
    #[test]
    fn accepted_and_consumed_unknown_or_cancelled_ticket_permanently_prevents_withdrawal() {
        for dispatched in [false, true] {
            let (session, _rx, r) = idle_corner_lane();
            let id = session.submit(r).unwrap();
            lock(&session.state)
                .tickets
                .get_mut(&id)
                .unwrap()
                .may_have_dispatched = dispatched;
            session.cancel(id).unwrap();
            assert_eq!(
                session.poll(id).unwrap().status,
                if dispatched { UNKNOWN } else { CANCELLED }
            );
            assert!(lock(&session.state).tickets.is_empty());
            assert_eq!(session.fence_unsubmitted_corner_hide(r), Err(BUSY));
        }
    }
    #[test]
    fn only_original_qualified_hide_can_exclude_an_intent_after_revocation() {
        let (session, rx, r) = idle_corner_lane();
        session.epoch.store(2, Ordering::Release);
        for invalid in [
            Request { epoch: 2, ..r },
            Request {
                operation: RESTORE,
                ..r
            },
            Request {
                generation: [0; 16],
                ..r
            },
            Request {
                backend: SPACES,
                ..r
            },
        ] {
            assert_eq!(session.fence_unsubmitted_corner_hide(invalid), Err(INVALID));
        }
        assert_eq!(session.fence_unsubmitted_corner_hide(r), Ok(()));
        assert_eq!(session.submit(r), Err(INVALID));
        assert_eq!(session.submit(Request { epoch: 2, ..r }), Err(BUSY));
        assert!(rx.try_recv().is_err() && lock(&session.state).owner.is_none());
        session.close().unwrap();
        assert_eq!(session.fence_unsubmitted_corner_hide(r), Err(CLOSED));
        let (readonly, _rx, r) = idle_corner_lane();
        lock(&readonly.state).corner_hides = None;
        assert_eq!(readonly.fence_unsubmitted_corner_hide(r), Err(INCOMPATIBLE));
    }
    #[test]
    fn cleanup_after_a_denied_startup_cannot_release_a_business_window() {
        let mut s = State::default();
        let cleanup = Request {
            operation: CLEAN_LAUNCH,
            backend: SPACES,
            ..Default::default()
        };
        assert!(s.can_run_probe(&cleanup));
        let unrelated = Request {
            operation: HIDE,
            backend: SPACES,
            member: [3; 16],
            ..Default::default()
        };
        s.record_write(&unrelated, Outcome::new(UNKNOWN));
        assert!(!s.can_run_probe(&cleanup));
        assert!(s.owner.is_some() && !s.unresolved.is_empty());
    }
    #[test]
    fn bounded_queue_and_terminal_timeout_do_not_depend_on_a_stalled_worker() {
        let (tx, _rx) = mpsc::sync_channel(LIMIT);
        let session = Session {
            tx,
            state: Default::default(),
            epoch: Arc::new(AtomicU64::new(1)),
            sequence: AtomicU64::new(1),
        };
        let req = Request {
            operation: HEALTH,
            backend: CORNER,
            intent: [1; 16],
            timeout_ms: 1000,
            epoch: 1,
            ..Default::default()
        };
        let ids: Vec<_> = (0..LIMIT).map(|_| session.submit(req).unwrap()).collect();
        assert_eq!(session.submit(req), Err(BUSY));
        let id = ids[0];
        lock(&session.state).tickets.get_mut(&id).unwrap().began =
            Instant::now() - Duration::from_secs(2);
        assert_eq!(session.poll(id).unwrap().status, TIMEOUT);
        session.cancel(ids[1]).unwrap();
        assert_eq!(session.poll(ids[1]).unwrap().status, CANCELLED);
        let mut s = lock(&session.state);
        let t = s.tickets.get_mut(&ids[2]).unwrap();
        t.may_have_dispatched = true;
        t.cancelled.store(true, Ordering::Release);
        drop(s);
        assert_eq!(session.poll(ids[2]).unwrap().status, UNKNOWN);
        assert_eq!(lock(&session.state).owner, Some(CORNER));
        assert_eq!(session.close(), Err(BUSY));
    }
    #[test]
    fn returning_a_different_member_or_group_generation_cannot_release_the_original_lease() {
        let mut s = State::default();
        let original = Request {
            backend: CORNER,
            operation: HIDE,
            member: [1; 16],
            lifetime: [2; 16],
            group: [3; 16],
            generation: [4; 16],
            display: [5; 16],
            native_space: [6; 16],
            native_id: 7,
            pid: 40,
            birth: 90,
            window: 71,
            ..Default::default()
        };
        s.record_write(&original, Outcome::new(UNKNOWN));
        let r = Request {
            operation: RESTORE,
            intent: [24; 16],
            epoch: 2,
            ..original
        };
        let visible = Outcome {
            status: PASS,
            flags: VISIBLE | AX_VALID | CG_VALID | MEMBERSHIP_VALID,
            native_id: original.native_id,
            ..Default::default()
        };
        for other in [
            Request {
                member: [8; 16],
                ..r
            },
            Request {
                lifetime: [9; 16],
                ..r
            },
            Request {
                group: [8; 16],
                ..r
            },
            Request {
                generation: [9; 16],
                ..r
            },
            Request {
                display: [8; 16],
                ..r
            },
            Request {
                native_space: [9; 16],
                ..r
            },
            Request { native_id: 10, ..r },
            Request { pid: 81, ..r },
            Request { birth: 91, ..r },
            Request { window: 72, ..r },
        ] {
            s.record_write(
                &other,
                Outcome {
                    native_id: other.native_id,
                    ..visible
                },
            );
            assert_eq!(s.owner, Some(CORNER));
            assert_eq!(s.unresolved.len(), 1);
        }
        for bad in [
            Outcome {
                native_id: original.native_id + 1,
                ..visible
            },
            Outcome {
                flags: visible.flags | HIDDEN,
                ..visible
            },
            Outcome {
                flags: visible.flags | OWNED,
                ..visible
            },
            Outcome {
                flags: visible.flags & !AX_VALID,
                ..visible
            },
            Outcome {
                flags: visible.flags & !CG_VALID,
                ..visible
            },
            Outcome {
                flags: visible.flags & !MEMBERSHIP_VALID,
                ..visible
            },
            Outcome {
                flags: visible.flags & !VISIBLE,
                ..visible
            },
        ] {
            assert_eq!(s.record_write(&r, bad).status, UNKNOWN);
            assert_eq!(s.owner, Some(CORNER));
            assert_eq!(s.unresolved.len(), 1);
        }
        assert_eq!(s.record_write(&r, visible).status, PASS);
        assert_eq!(s.owner, None);
        assert!(s.unresolved.is_empty());
    }

    #[test]
    fn a_revoked_product_owner_can_restore_but_cannot_rearm_itself_with_the_next_epoch() {
        for backend in [CORNER, SPACES] {
            let grant = Some(crate::Grant {
                backend,
                evidence: [1; 16],
            });
            for operation in [HIDE, SHOW, LAUNCH, RESTORE, CLEAN_LAUNCH, TRIAL] {
                let r = Request {
                    backend,
                    operation,
                    epoch: ACQUISITION_EPOCH,
                    ..Default::default()
                };
                assert_eq!(
                    qualified_write(grant, &r),
                    backend == CORNER && matches!(operation, HIDE | SHOW | RESTORE)
                );
                let next = Request {
                    epoch: ACQUISITION_EPOCH + 1,
                    ..r
                };
                assert_eq!(
                    qualified_write(grant, &next),
                    backend == CORNER && operation == RESTORE
                );
                assert!(!qualified_write(None, &next));
                assert!(!qualified_write(
                    grant,
                    &Request {
                        backend: if backend == CORNER { SPACES } else { CORNER },
                        ..r
                    }
                ));
            }
        }
    }

    #[test]
    fn guarded_return_mode_follows_the_terminal_ticket_even_after_a_successful_worker_read() {
        for (revoke, consume_timeout) in [(false, false), (true, false), (true, true)] {
            let (session, rx, r) = idle_corner_lane();
            let id = session.submit(r).unwrap();
            let job = rx.recv().unwrap();
            let publication = Arc::new(OnceLock::new());
            {
                let mut state = lock(&session.state);
                state.running = Some(id);
                let ticket = state.tickets.get_mut(&id).unwrap();
                ticket.may_have_dispatched = true;
                // Share the same cell retained by a per-hide ReturnGuard, without opening a GUI.
                ticket.hide_publication = Some(publication.clone());
                if consume_timeout {
                    ticket.began = Instant::now() - Duration::from_millis(r.timeout_ms.into()) - CORNER_READBACK_GRACE;
                }
            }
            let control = Control {
                original_held_peer: None, minimized_origin_input: None,
                ticket: 0,
                epoch: session.epoch.clone(), expected: r.epoch, cancelled: job.cancelled,
                deadline: Instant::now() + Duration::from_secs(1), write: true,
                spaces_route: None, corner_input_check: false, guardian: None,
            };
            let identity = AX_VALID | CG_VALID | MEMBERSHIP_VALID | OWNED;
            let worker_read = Outcome {
                status: PASS, flags: identity | HIDDEN | INPUT_SAFE, owned: 1, native_id: r.native_id,
                frame: Rect {x: 1399., y: 850., ..r.frame}, ..Default::default()
            };
            if revoke { session.cancel(id).unwrap(); }
            if consume_timeout { assert_eq!(session.poll(id).unwrap().status, UNKNOWN); }
            lock(&session.state).finish_job(id, r, &control, true, worker_read, Duration::ZERO);
            assert_eq!(publication.get().is_some(), !revoke && !consume_timeout);
            if consume_timeout {
                assert!(matches!(session.poll(id), Err(NO_TICKET)));
            } else {
                let receipt = session.poll(id).unwrap();
                assert_eq!(receipt.flags, if revoke { identity | CORNER_RECOVERY_FRAME } else { worker_read.flags });
                assert_eq!(receipt.frame, worker_read.frame);
            }
        }
    }
    #[test]
    fn a_revoked_inflight_park_delivers_only_an_exact_recovery_frame() {
        let (session, rx, r) = idle_corner_lane();
        let id = session.submit(r).unwrap();
        let job = rx.recv().unwrap();
        {
            let mut s = lock(&session.state);
            s.running = Some(id);
            s.tickets.get_mut(&id).unwrap().may_have_dispatched = true;
        }
        session.cancel(id).unwrap();
        assert!(matches!(session.poll(id), Err(PENDING)));
        let control = Control {
            original_held_peer: None, minimized_origin_input: None,
            ticket: 0,
            epoch: session.epoch.clone(), expected: r.epoch, cancelled: job.cancelled,
            deadline: Instant::now() + Duration::from_secs(1), write: true,
            spaces_route: None, corner_input_check: false, guardian: None,
        };
        assert!(!control.may_write());
        let identity = AX_VALID | CG_VALID | MEMBERSHIP_VALID | OWNED;
        let measured = Outcome {
            status: PASS, flags: identity | HIDDEN | INPUT_SAFE, owned: 1, native_id: r.native_id,
            frame: Rect { x: 1399., y: 850., ..r.frame }, ..Default::default()
        };
        lock(&session.state).finish_job(id, r, &control, true, measured, Duration::ZERO);
        let receipt = session.poll(id).unwrap();
        assert_eq!(receipt.status, UNKNOWN);
        assert_eq!(receipt.flags, identity | CORNER_RECOVERY_FRAME);
        assert_eq!((receipt.native_id, receipt.frame), (r.native_id, measured.frame));
        assert_eq!(session.close(), Err(BUSY));
        for stale in [
            Outcome { native_id: r.native_id + 1, ..measured },
            Outcome { flags: measured.flags & !MEMBERSHIP_VALID, ..measured },
            Outcome { flags: measured.flags | VISIBLE, ..measured },
            Outcome { frame: Rect::default(), ..measured },
            Outcome { owned: 0, ..measured },
        ] {
            let late = stale.only_for_corner_recovery(r.native_id, INTERRUPTED_CORNER_PARK);
            assert_eq!((late.status, late.flags, late.native_id, late.frame), (UNKNOWN, OWNED, 0, Rect::default()));
        }
    }
    #[test]
    fn a_stalled_corner_setter_releases_its_ticket_but_keeps_ownership_after_the_grace() {
        let (session, _rx, r) = idle_corner_lane();
        let id = session.submit(r).unwrap();
        let mut s = lock(&session.state);
        s.running = Some(id);
        let ticket = s.tickets.get_mut(&id).unwrap();
        ticket.may_have_dispatched = true;
        ticket.began = Instant::now() - Duration::from_millis(r.timeout_ms.into()) - CORNER_READBACK_GRACE;
        drop(s);
        let receipt = session.poll(id).unwrap();
        assert_eq!((receipt.status, receipt.flags), (UNKNOWN, 0));
        assert!(matches!(session.poll(id), Err(NO_TICKET)));
        assert_eq!(session.close(), Err(BUSY));
    }
    #[test]
    fn a_late_visible_callback_cannot_retire_ownership_after_poll_returned_unknown() {
        let (tx, _rx) = mpsc::sync_channel(LIMIT);
        let session = Session {
            tx,
            state: Default::default(),
            epoch: Arc::new(ACQUISITION_EPOCH.into()),
            sequence: AtomicU64::new(1),
        };
        let r = Request {
            operation: RESTORE,
            backend: CORNER,
            intent: [1; 16],
            group: [2; 16],
            member: [3; 16],
            generation: [4; 16],
            lifetime: [5; 16],
            display: [6; 16],
            native_space: [7; 16],
            pid: 40,
            birth: 90,
            window: 71,
            native_id: 7,
            epoch: ACQUISITION_EPOCH,
            timeout_ms: 1000,
            frame: Rect {
                x: 5.,
                y: 5.,
                width: 100.,
                height: 100.,
            },
            ..Default::default()
        };
        let id = session.submit(r).unwrap();
        let cancelled = {
            let mut s = lock(&session.state);
            s.running = Some(id);
            let t = s.tickets.get_mut(&id).unwrap();
            t.may_have_dispatched = true;
            t.cancelled.clone()
        };
        session.cancel(id).unwrap();
        assert_eq!(session.poll(id).unwrap().status, UNKNOWN);
        let control = Control {
            original_held_peer: None, minimized_origin_input: None,
            ticket: 0,
            epoch: session.epoch.clone(),
            expected: r.epoch,
            cancelled,
            deadline: Instant::now() + Duration::from_secs(5),
            write: true,
            spaces_route: None,
            corner_input_check: false,
            guardian: None,
        };
        let visible = Outcome {
            status: PASS,
            flags: VISIBLE | AX_VALID | CG_VALID | MEMBERSHIP_VALID,
            native_id: r.native_id,
            ..Default::default()
        };
        lock(&session.state).finish_job(id, r, &control, true, visible, Duration::ZERO);
        assert!(matches!(session.poll(id), Err(NO_TICKET)));
        assert_eq!(session.close(), Err(BUSY));
        // A separate, fresh restore of this exact lease carries new independent evidence.
        let newer = Request {
            intent: [8; 16],
            ..r
        };
        assert_eq!(
            lock(&session.state).record_write(&newer, visible).status,
            PASS
        );
        assert_eq!(session.close(), Ok(()));
    }
}
