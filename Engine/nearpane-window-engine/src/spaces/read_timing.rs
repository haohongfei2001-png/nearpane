//! Bounded, opt-in timings of the existing read path. No extra native queries,
//! deadlines or retries; an early return records the exact unfinished stage.
use super::{Check, Fault, Window};
use std::fmt;
use std::fmt::Write;
use std::io::Write as _;
use std::time::{Duration, Instant};

pub(super) struct ReadTiming {
    operation: &'static str,
    window: Window,
    state: Option<Timing>,
}
struct Timing {
    began: Instant,
    last: Instant,
    stage: &'static str,
    stages: [(&'static str, Duration); 10],
    count: usize,
    completed: bool,
}
impl ReadTiming {
    pub(super) fn new(operation: &'static str, window: Window, stage: &'static str) -> Self {
        let state = std::env::var_os("NP_SPACES_LAUNCH_TRACE").map(|_| {
            let began = Instant::now();
            Timing { began, last: began, stage, stages: [("", Duration::ZERO); 10], count: 0, completed: false }
        });
        Self { operation, window, state }
    }
    pub(super) fn stage(&mut self, next: &'static str) {
        if let Some(t) = &mut self.state {
            let now = Instant::now();
            if t.count < t.stages.len() {
                t.stages[t.count] = (t.stage, now.saturating_duration_since(t.last));
                t.count += 1;
            }
            t.last = now;
            t.stage = next;
        }
    }
    pub(super) fn completed(&mut self) {
        if let Some(t) = &mut self.state { t.completed = true; }
    }
}
impl Drop for ReadTiming {
    fn drop(&mut self) {
        let Some(t) = self.state.as_ref() else { return };
        let final_stage = t.stage;
        self.stage(final_stage);
        let t = self.state.as_ref().unwrap();
        let mut stages = String::new();
        for (i, (name, elapsed)) in t.stages[..t.count].iter().enumerate() {
            let _ = write!(stages, "{}{{\"stage\":\"{}\",\"durationMS\":{:.3}}}",
                if i == 0 { "" } else { "," }, name, elapsed.as_secs_f64() * 1000.0);
        }
        // Diagnostics must not panic during this Drop (or another Drop while
        // unwinding), even if the trace consumer has closed its stderr pipe.
        let _ = writeln!(std::io::stderr().lock(), "{{\"event\":\"spacesNativeReadTiming\",\"operation\":\"{}\",\"window\":{},\"pid\":{},\"completed\":{},\"finalStage\":\"{}\",\"durationMS\":{:.3},\"stages\":[{}]}}",
            self.operation, self.window.number, self.window.pid, t.completed, final_stage,
            t.last.saturating_duration_since(t.began).as_secs_f64() * 1000.0, stages);
    }
}

// One summary per issued move, including early returns. Full views remain
// independently timed above; no polling iteration emits another stage record.
pub(super) enum AckShape {
    Scope,
    Forward { count: usize, target_present: bool, source_present: bool },
    Reverse { count: usize, window_present: bool },
    Fault(Fault),
}
impl fmt::Display for AckShape {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Scope => f.write_str(r#"{"scopeAndAuthorityMatched":true}"#),
            Self::Forward { count, target_present, source_present } =>
                write!(f, r#"{{"spaceCount":{count},"targetPresent":{target_present},"sourcePresent":{source_present}}}"#),
            Self::Reverse { count, window_present } =>
                write!(f, r#"{{"windowCount":{count},"originalWindowPresent":{window_present}}}"#),
            Self::Fault(Fault(status, why)) =>
                write!(f, r#"{{"status":{status},"detail":{}}}"#, *why as u32),
        }
    }
}
struct AckRead {
    stage: &'static str,
    offset: Duration,
    duration: Duration,
    result: AckShape,
}
pub(super) struct MoveConfirmationTiming {
    enabled: bool,
    window: Window,
    target: u64,
    began: Instant,
    acknowledgement_budget: Duration,
    first_view_start_budget: Duration,
    acknowledged: Option<Duration>,
    ack_attempts: u32,
    first_ack_reads: Vec<AckRead>,
    latest_retry_reads: Vec<AckRead>,
    latest_wait: Option<(Duration, Duration)>,
    pending_wait: Option<(Duration, Duration)>,
    full_view_attempts: u32,
    positive_full_views: u32,
    completed: bool,
}
impl MoveConfirmationTiming {
    pub(super) fn new(window: Window, target: u64, began: Instant,
        acknowledgement_budget: Duration, first_view_start_budget: Duration) -> Self {
        let enabled = std::env::var_os("NP_SPACES_LAUNCH_TRACE").is_some();
        Self { enabled,
            window, target, began, acknowledgement_budget, first_view_start_budget,
            acknowledged: None, ack_attempts: 0, first_ack_reads: Vec::with_capacity(if enabled { 5 } else { 0 }),
            latest_retry_reads: Vec::new(), latest_wait: None, pending_wait: None,
            full_view_attempts: 0, positive_full_views: 0, completed: false }
    }
    pub(super) fn begin_ack_attempt(&mut self) {
        self.ack_attempts = self.ack_attempts.saturating_add(1);
        self.latest_retry_reads.clear();
        self.latest_wait = self.pending_wait.take();
    }
    // Keep the first attempt and overwrite the last retry in place. A missing
    // stage means that query was never reached, even when the deadline expired.
    pub(super) fn ack_read<T>(&mut self, stage: &'static str, now: impl Fn() -> Instant,
        read: impl FnOnce() -> Check<T>, shape: impl FnOnce(&T) -> AckShape) -> Check<T> {
        if !self.enabled { return read(); }
        let start = now();
        let result = read();
        let end = now();
        let reads = if self.ack_attempts == 1 { &mut self.first_ack_reads } else { &mut self.latest_retry_reads };
        reads.push(AckRead { stage,
            offset: start.saturating_duration_since(self.began), duration: end.saturating_duration_since(start),
            result: match &result { Ok(value) => shape(value), Err(fault) => AckShape::Fault(*fault) },
        });
        result
    }
    pub(super) fn wait_before_retry(&mut self, now: impl Fn() -> Instant, wait: impl FnOnce()) {
        if !self.enabled { return wait(); }
        let start = now().saturating_duration_since(self.began);
        wait();
        self.pending_wait = Some((start, now().saturating_duration_since(self.began)));
    }
    pub(super) fn acknowledged(&mut self, now: Instant) {
        self.acknowledged = Some(now.saturating_duration_since(self.began));
    }
    pub(super) fn begin_full_view(&mut self) {
        self.full_view_attempts = self.full_view_attempts.saturating_add(1);
    }
    pub(super) fn positive_full_view(&mut self) {
        self.positive_full_views = self.positive_full_views.saturating_add(1);
    }
    pub(super) fn completed(&mut self) { self.completed = true; }
}
impl Drop for MoveConfirmationTiming {
    fn drop(&mut self) {
        if !self.enabled { return; }
        let ack = self.acknowledged.map_or_else(|| "null".to_owned(),
            |elapsed| format!("{:.3}", elapsed.as_secs_f64() * 1000.0));
        let stage = if self.completed { "completed" }
            else if self.acknowledged.is_some() { "full-confirmation" }
            else { "membership-acknowledgement" };
        let duration = Instant::now().saturating_duration_since(self.began);
        let format_reads = |attempt: &[AckRead]| {
            let mut reads = String::new();
            for (i, read) in attempt.iter().enumerate() {
                let _ = write!(reads, r#"{}{{"stage":"{}","startMS":{:.3},"durationMS":{:.3},"result":{}}}"#,
                    if i == 0 { "" } else { "," }, read.stage, read.offset.as_secs_f64() * 1000.0,
                    read.duration.as_secs_f64() * 1000.0, read.result);
            }
            reads
        };
        let first = format_reads(&self.first_ack_reads);
        // Only the failed receipt needs the terminal retry. Its start offset and
        // call durations distinguish a late entry from an expensive native read.
        let format_wait = |(start, end): (Duration, Duration)| {
            format!(r#"{{"startMS":{:.3},"endMS":{:.3}}}"#,
                start.as_secs_f64() * 1000.0, end.as_secs_f64() * 1000.0)
        };
        let mut terminal = if self.acknowledged.is_none() && self.ack_attempts > 1 {
            let wait = self.latest_wait.map_or_else(|| "null".to_owned(), format_wait);
            format!(r#","lastAcknowledgementReads":[{}],"waitBeforeLastAcknowledgement":{wait}"#,
                format_reads(&self.latest_retry_reads))
        } else { String::new() };
        if let Some(wait) = self.pending_wait {
            let _ = write!(terminal, r#","waitWithoutAcknowledgementRetry":{}"#, format_wait(wait));
        }
        let _ = writeln!(std::io::stderr().lock(), "{{\"event\":\"spacesMoveConfirmation\",\"window\":{},\"pid\":{},\"target\":{},\"completed\":{},\"finalStage\":\"{}\",\"acknowledgementMS\":{},\"acknowledgementBudgetMS\":{:.3},\"firstFullViewStartBudgetMS\":{:.3},\"positiveCompletionAuthority\":\"originalRequest\",\"fullViewAttempts\":{},\"positiveFullViews\":{},\"durationMS\":{:.3},\"acknowledgementAttempts\":{},\"firstAcknowledgementReads\":[{}]{}}}",
            self.window.number, self.window.pid, self.target, self.completed, stage, ack,
            self.acknowledgement_budget.as_secs_f64() * 1000.0,
            self.first_view_start_budget.as_secs_f64() * 1000.0,
            self.full_view_attempts, self.positive_full_views,
            duration.as_secs_f64() * 1000.0, self.ack_attempts, first, terminal);
    }
}
