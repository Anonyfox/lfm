//! notify 8.2.2 inotify::handle_inotify reads successive buffers from one
//! inotify fd in FIFO order and calls the handler inline, including MOVED_FROM.
//! But it installs recursive watches *after* dispatch. A second FIFO stage waits
//! for registration on the notify thread before publishing a new subtree or
//! any later cookie. Files already in the directory are covered by its path.
//! Neither registration nor a wedged notify thread can block the dev loop.
use super::skipped;
use notify::event::{AccessKind, AccessMode, ModifyKind};
use notify::{Event, EventKind, RecursiveMode, Watcher};
use std::io::{self, Read, Write};
use std::os::unix::{
    io::{AsRawFd, RawFd},
    net::UnixStream,
};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender, channel};
use std::time::Duration;

pub(super) struct Source {
    ready: UnixStream,
    events: Receiver<io::Result<Vec<PathBuf>>>,
    stop: Sender<Option<notify::Result<Event>>>,
}

fn covered(watcher: &mut notify::RecommendedWatcher, event: Event) -> io::Result<Vec<PathBuf>> {
    if event.need_rescan() || event.paths.is_empty() {
        return Err(io::Error::other("lost file events"));
    }
    if matches!(
        event.kind,
        EventKind::Create(_) | EventKind::Modify(ModifyKind::Name(_))
    ) {
        for path in &event.paths {
            if crate::platform::identity(path, false).is_ok_and(|m| m.is_dir()) {
                watcher
                    .watch(path, RecursiveMode::Recursive)
                    .map_err(io::Error::other)?;
            }
        }
    }
    Ok(event.paths)
}

impl Source {
    pub fn new(root: &Path, skip: &[PathBuf]) -> io::Result<Self> {
        let (stop, raw) = channel();
        let send = stop.clone();
        let state = root.join(".lfm");
        let skip = skip.to_vec();
        let handler = move |mut result: notify::Result<Event>| {
            if let Ok(e) = &mut result
                && !e.need_rescan()
                && !e.paths.is_empty()
            {
                if let EventKind::Access(kind) = e.kind
                    && kind != AccessKind::Close(AccessMode::Write)
                {
                    return;
                }
                // A fresh exclusive create is itself an ordered, named inotify event.
                e.paths.retain(|p| {
                    if p.starts_with(&state) {
                        return matches!(e.kind, EventKind::Create(_))
                            && p.parent() == Some(state.as_path())
                            && p.file_name()
                                .is_some_and(|s| s.as_encoded_bytes().starts_with(b"cookie-"));
                    }
                    !skipped(p, &skip)
                });
                if e.paths.is_empty() {
                    return;
                }
            }
            let _ = send.send(Some(result));
        };
        // A symlink to .lfm must not take over its inotify descriptor and
        // relabel private events with the spelling of the alias.
        let config = notify::Config::default().with_follow_symlinks(false);
        let mut watcher =
            notify::RecommendedWatcher::new(handler, config).map_err(io::Error::other)?;
        watcher
            .watch(root, RecursiveMode::Recursive)
            .map_err(io::Error::other)?;
        let (ready, mut signal) = UnixStream::pair()?;
        ready.set_nonblocking(true)?;
        let (tx, events) = channel();
        let dispatch = move || {
            while let Ok(Some(event)) = raw.recv() {
                let paths = event
                    .map_err(io::Error::other)
                    .and_then(|e| covered(&mut watcher, e));
                if tx.send(paths).is_err() || signal.write_all(&[1]).is_err() {
                    break;
                }
            }
        };
        std::thread::Builder::new()
            .name("lfm-watch".into())
            .spawn(dispatch)?;
        Ok(Self {
            ready,
            events,
            stop,
        })
    }

    pub fn fd(&self) -> RawFd {
        self.ready.as_raw_fd()
    }

    pub fn take(&mut self, wait: Duration) -> io::Result<Option<Vec<PathBuf>>> {
        // Clear readiness first. A send racing this read can only leave an extra wake.
        let _ = self.ready.read(&mut [0]);
        match self.events.recv_timeout(wait) {
            Ok(paths) => paths.map(Some),
            Err(RecvTimeoutError::Timeout) => Ok(None),
            Err(RecvTimeoutError::Disconnected) => Err(io::Error::other("watch ended")),
        }
    }
}

impl Drop for Source {
    fn drop(&mut self) {
        let _ = self.stop.send(None);
    }
}
