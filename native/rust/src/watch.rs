//! One ordered change stream per live site. The event loop borrows the readiness
//! descriptor and owns the cookie descriptors until acknowledgement or cancellation.
use crate::util::{Frame, answer, lock};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeSet, HashMap};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

#[cfg(target_os = "macos")]
#[path = "watch/kqueue.rs"]
mod backend;
#[cfg(not(target_os = "macos"))]
#[path = "watch/notify.rs"]
mod backend;

struct Watch {
    source: backend::Source,
    root: PathBuf,
    skip: Vec<PathBuf>,
    uncertain: bool,
}

fn watches() -> &'static Mutex<HashMap<u64, Arc<Mutex<Watch>>>> {
    static W: OnceLock<Mutex<HashMap<u64, Arc<Mutex<Watch>>>>> = OnceLock::new();
    W.get_or_init(Default::default)
}

#[derive(Deserialize)]
struct Start {
    root: PathBuf,
    skip: Vec<PathBuf>,
}

pub fn start(frame: &Frame) -> Result<Vec<u8>, String> {
    let Start { root, skip } =
        serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let source = backend::Source::new(&root, &skip).map_err(|e| e.to_string())?;
    let fd = source.fd();
    static NEXT: Mutex<u64> = Mutex::new(0);
    let id = {
        let mut n = lock(&NEXT);
        *n += 1;
        *n
    };
    let watch = Watch {
        source,
        root,
        skip,
        uncertain: false,
    };
    lock(watches()).insert(id, Arc::new(Mutex::new(watch)));
    answer(&serde_json::json!({"id":id, "fd":fd}))
}

fn skipped(path: &Path, skip: &[PathBuf]) -> bool {
    skip.iter().any(|s| path.starts_with(s))
}

#[derive(Deserialize)]
struct Next {
    id: u64,
    timeout_ms: u64,
    quiet_ms: u64,
    cookie: Option<(i32, String)>,
}

#[derive(Serialize)]
struct Changed {
    paths: BTreeSet<String>,
}

pub fn next(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Next =
        serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let w = lock(watches())
        .get(&req.id)
        .cloned()
        .ok_or("no such watch")?;
    let mut w = lock(&w);
    let mut paths = BTreeSet::new();
    if let Some((_fd, _path)) = req.cookie {
        #[cfg(target_os = "macos")]
        w.source.cookie(_fd, _path).map_err(|e| e.to_string())?;
        return answer(&Changed { paths });
    }
    let deadline = Instant::now() + Duration::from_millis(req.timeout_ms);
    // Bound a nonblocking drain even under continuous writes. The descriptor stays
    // readable for the rest. No acknowledgement is returned ahead of its batch.
    for _ in 0..4096 {
        let wait = if paths.is_empty() {
            deadline.saturating_duration_since(Instant::now())
        } else {
            Duration::from_millis(req.quiet_ms)
        };
        match w.source.take(wait) {
            Ok(Some(batch)) => {
                paths.extend(
                    batch
                        .into_iter()
                        .filter(|p| !skipped(p, &w.skip))
                        .map(|p| p.to_string_lossy().into_owned()),
                );
            }
            Ok(None) => break,
            Err(_) => {
                // Coverage may have been lost. Future cookies must also revalidate.
                w.uncertain = true;
                paths.insert(w.root.to_string_lossy().into_owned());
                break;
            }
        }
    }
    if w.uncertain && !paths.is_empty() {
        paths.insert(w.root.to_string_lossy().into_owned());
    }
    answer(&Changed { paths })
}

#[derive(Deserialize)]
struct Stop {
    id: u64,
}

pub fn stop(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Stop =
        serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    lock(watches()).remove(&req.id);
    answer(&serde_json::json!({}))
}
