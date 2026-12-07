//! Watching a site for lfm dev (design section 9): native file events (inotify on Linux, kqueue on
//! macOS, where FSEvents would load CoreServices into every lfm process), coalesced into one change.
//! A watch is started once and asked for its next change, which blocks until a file under the site
//! changes and then waits until the changes stop for a moment, so an editor's write-and-rename save
//! or a formatter run is one change.
use crate::util::{answer, lock, Frame};
use notify::{RecursiveMode, Watcher};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeSet, HashMap};
use std::path::PathBuf;
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

struct Watch {
    _watcher: notify::RecommendedWatcher,
    events: Receiver<notify::Result<notify::Event>>,
    skip: Vec<PathBuf>,
}

fn watches() -> &'static Mutex<HashMap<u64, Arc<Mutex<Watch>>>> {
    static W: OnceLock<Mutex<HashMap<u64, Arc<Mutex<Watch>>>>> = OnceLock::new();
    W.get_or_init(Default::default)
}

/// kqueue holds a descriptor per watched file: the soft limit goes to the hard one.
fn raise_file_limit() {
    // SAFETY: getrlimit and setrlimit only read and write the struct passed.
    unsafe {
        let mut l = libc::rlimit { rlim_cur: 0, rlim_max: 0 };
        if libc::getrlimit(libc::RLIMIT_NOFILE, &mut l) == 0 {
            // macOS refuses more than OPEN_MAX for the soft limit, whatever the hard one says.
            let max = if cfg!(target_os = "macos") { l.rlim_max.min(10240) } else { l.rlim_max };
            if l.rlim_cur < max {
                l.rlim_cur = max;
                let _ = libc::setrlimit(libc::RLIMIT_NOFILE, &l);
            }
        }
    }
}

#[derive(Deserialize)]
struct Start { root: String, skip: Vec<String> }

#[derive(Serialize)]
struct Started { id: u64 }

pub fn start(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Start = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    raise_file_limit();
    let (tx, rx) = channel();
    let mut watcher = notify::recommended_watcher(move |e| { let _ = tx.send(e); }).map_err(|e| e.to_string())?;
    watcher.watch(std::path::Path::new(&req.root), RecursiveMode::Recursive).map_err(|e| e.to_string())?;
    static NEXT: OnceLock<Mutex<u64>> = OnceLock::new();
    let id = { let mut n = lock(NEXT.get_or_init(Default::default)); *n += 1; *n };
    lock(watches()).insert(id, Arc::new(Mutex::new(Watch { _watcher: watcher, events: rx, skip: req.skip.into_iter().map(PathBuf::from).collect() })));
    answer(&Started { id })
}

#[derive(Deserialize)]
struct Next { id: u64, timeout_ms: u64, quiet_ms: u64 }

#[derive(Serialize)]
struct Changed { paths: Vec<String> }

/// The next change: every path that changed until no event came for `quiet_ms`, waiting at most
/// `timeout_ms` for the first. Paths under a skipped folder (the output, the cache) are not changes.
pub fn next(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Next = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let w = lock(watches()).get(&req.id).cloned().ok_or("no such watch")?;
    let w = lock(&w);
    let mut paths = BTreeSet::new();
    let skip = &w.skip;
    let take = |paths: &mut BTreeSet<String>, e: notify::Result<notify::Event>| {
        if let Ok(e) = e {
            for p in e.paths {
                if !skip.iter().any(|s| p.starts_with(s)) {
                    paths.insert(p.to_string_lossy().into_owned());
                }
            }
        }
    };
    let deadline = Instant::now() + Duration::from_millis(req.timeout_ms);
    // The first relevant event, or the timeout.
    while paths.is_empty() {
        let left = deadline.saturating_duration_since(Instant::now());
        match w.events.recv_timeout(left) {
            Ok(e) => take(&mut paths, e),
            Err(RecvTimeoutError::Timeout) => return answer(&Changed { paths: vec![] }),
            Err(RecvTimeoutError::Disconnected) => return Err("the watch ended".into()),
        }
    }
    // Then everything until it is quiet.
    while let Ok(e) = w.events.recv_timeout(Duration::from_millis(req.quiet_ms)) {
        take(&mut paths, e);
    }
    answer(&Changed { paths: paths.into_iter().collect() })
}

#[derive(Deserialize)]
struct Stop { id: u64 }

pub fn stop(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Stop = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    lock(watches()).remove(&req.id);
    answer(&serde_json::json!({}))
}
