//! Watching a site for lfm dev (design section 9): native file events (inotify on Linux, kqueue on
//! macOS, where FSEvents would load CoreServices into every lfm process), coalesced into one change.
//! A watch is started once and asked for its next change, which blocks until a file under the site
//! changes and then waits until the changes stop for a moment, so an editor's write-and-rename save
//! or a formatter run is one change.
use crate::util::{answer, lock, Frame};
use notify::event::{AccessKind, AccessMode, ModifyKind};
use notify::{EventKind, RecursiveMode, Watcher};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeSet, HashMap};
use std::path::PathBuf;
use std::io::Write;
use std::os::unix::{io::AsRawFd, net::UnixStream};
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

struct Watch {
    watcher: notify::RecommendedWatcher,
    _ready: UnixStream,
    events: Receiver<notify::Result<notify::Event>>,
    root: PathBuf,
    children: BTreeSet<PathBuf>,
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
            // OPEN_MAX limits the length of poll's array on Darwin. The process
            // can still open more files than that for kqueue. Older kernels
            // that refuse the hard limit still get the portable ceiling.
            let old = l.rlim_cur;
            l.rlim_cur = l.rlim_max;
            if old < l.rlim_cur && libc::setrlimit(libc::RLIMIT_NOFILE, &l) != 0
                && cfg!(target_os = "macos") && old < 10240
            {
                l.rlim_cur = l.rlim_max.min(10240);
                let _ = libc::setrlimit(libc::RLIMIT_NOFILE, &l);
            }
        }
    }
}

#[derive(Deserialize)]
struct Start { root: String, skip: Vec<String> }

#[derive(Serialize)]
struct Started { id: u64, fd: i32 }

// A swap of the output changes its parent's directory on kqueue. Report the names
// added or removed there, leaving out the output as for a named event. A rescan
// always goes through as the root, even if its immediate children stayed the same.
fn children(root: &std::path::Path) -> Result<BTreeSet<PathBuf>, String> {
    std::fs::read_dir(root)
        .and_then(|entries| entries.map(|e| e.map(|e| e.path())).collect())
        .map_err(|e| e.to_string())
}

pub fn start(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Start = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    raise_file_limit();
    let (tx, rx) = channel();
    // A readable descriptor lets the server sleep until a change, a request or a deadline.
    // The channel owns the events. A full socket is already readable.
    let (ready, mut signal) = UnixStream::pair().map_err(|e| e.to_string())?;
    signal.set_nonblocking(true).map_err(|e| e.to_string())?;
    let fd = ready.as_raw_fd();
    let mut watcher = notify::recommended_watcher(move |e: notify::Result<notify::Event>| {
        // inotify reports our own reads. Only a writer closing can represent a save.
        if let Ok(ref event) = e
            && !event.need_rescan()
            && matches!(event.kind, EventKind::Access(kind) if kind != AccessKind::Close(AccessMode::Write))
        {
            return;
        }
        if tx.send(e).is_ok() {
            while matches!(signal.write(&[1]), Err(ref e) if e.kind() == std::io::ErrorKind::Interrupted) {}
        }
    }).map_err(|e| e.to_string())?;
    watcher.watch(std::path::Path::new(&req.root), RecursiveMode::Recursive).map_err(|e| e.to_string())?;
    static NEXT: OnceLock<Mutex<u64>> = OnceLock::new();
    let id = { let mut n = lock(NEXT.get_or_init(Default::default)); *n += 1; *n };
    let root = PathBuf::from(req.root);
    let watch = Watch {
        watcher,
        _ready: ready,
        events: rx,
        children: children(&root)?,
        root,
        skip: req.skip.into_iter().map(PathBuf::from).collect(),
    };
    lock(watches()).insert(id, Arc::new(Mutex::new(watch)));
    answer(&Started { id, fd })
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
    let mut w = lock(&w);
    let mut paths = BTreeSet::new();
    let skip = &w.skip;
    let mut replaced = BTreeSet::new();
    let mut directory = false;
    let mut take = |paths: &mut BTreeSet<String>, directory: &mut bool, e: notify::Result<notify::Event>| {
        // An overflow or an event without a path breaks the chain of evidence. A change to
        // the root asks dev to check the whole tree again.
        let e = match e {
            Ok(e) if !e.need_rescan() && !e.paths.is_empty() => e,
            _ => {
                paths.insert(w.root.to_string_lossy().into_owned());
                return;
            }
        };
        for p in e.paths {
            if p == w.root && matches!(e.kind, EventKind::Modify(ModifyKind::Data(_) | ModifyKind::Any)) {
                *directory = true;
            } else if !skip.iter().any(|s| p.starts_with(s)) {
                // kqueue watches the inode. notify drops that watch on rename or
                // deletion, even when the editor already put a new file at the path.
                if cfg!(target_os = "macos")
                    && matches!(e.kind, EventKind::Remove(_) | EventKind::Modify(ModifyKind::Name(_)))
                {
                    replaced.insert(p.clone());
                }
                paths.insert(p.to_string_lossy().into_owned());
            }
        }
    };
    let deadline = Instant::now() + Duration::from_millis(req.timeout_ms);
    // The first relevant event, or the timeout.
    while paths.is_empty() && !directory {
        let left = deadline.saturating_duration_since(Instant::now());
        match w.events.recv_timeout(left) {
            Ok(e) => take(&mut paths, &mut directory, e),
            Err(RecvTimeoutError::Timeout) => return answer(&Changed { paths: vec![] }),
            Err(RecvTimeoutError::Disconnected) => return Err("the watch ended".into()),
        }
    }
    // Then everything until it is quiet.
    while let Ok(e) = w.events.recv_timeout(Duration::from_millis(req.quiet_ms)) {
        take(&mut paths, &mut directory, e);
    }
    if directory {
        let now = children(&w.root)?;
        for p in w.children.symmetric_difference(&now) {
            if !skip.iter().any(|s| p.starts_with(s)) {
                paths.insert(p.to_string_lossy().into_owned());
            }
        }
        w.children = now;
    }
    for path in replaced {
        if path.exists() {
            w.watcher.watch(&path, RecursiveMode::Recursive).map_err(|e| e.to_string())?;
        }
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
