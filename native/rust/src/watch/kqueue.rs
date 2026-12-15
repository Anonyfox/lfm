//! notify 8.2.2 handle_kqueue polls one knote at a time (kqueue 1.2.1
//! get_event), but synthesizes Create for just the first unknown child of a
//! directory and defers watch installation until after dispatch. In particular
//! an older .lfm directory activation could acknowledge a newer cookie.
//!
//! Use the same EV_CLEAR vnode queue directly. Ordinary knotes are returned in
//! activation order; coalescing retains the earlier position. Only a NOTE_WRITE
//! on a separately armed, fresh cookie vnode acknowledges a check. Finish all
//! preceding directory reconciliations before returning that acknowledgement.
use super::skipped;
use std::collections::HashMap;
use std::fs::{File, OpenOptions};
use std::io;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::os::unix::io::{AsRawFd, FromRawFd, RawFd};
use std::path::{Path, PathBuf};
use std::time::Duration;

struct Node {
    file: File,
    children: Option<HashMap<PathBuf, (u64, u64)>>,
}

pub(super) struct Source {
    queue: File,
    root: PathBuf,
    skip: Vec<PathBuf>,
    nodes: HashMap<PathBuf, Node>,
    paths: HashMap<RawFd, PathBuf>,
    cookies: HashMap<RawFd, PathBuf>,
}

/// kqueue holds a descriptor per watched file: the soft limit goes to the hard one.
fn raise_file_limit() {
    // SAFETY: getrlimit and setrlimit only read and write the struct passed.
    unsafe {
        let mut l = libc::rlimit {
            rlim_cur: 0,
            rlim_max: 0,
        };
        if libc::getrlimit(libc::RLIMIT_NOFILE, &mut l) == 0 {
            // OPEN_MAX limits the length of poll's array on Darwin. The process
            // can still open more files than that for kqueue. Older kernels
            // that refuse the hard limit still get the portable ceiling.
            let old = l.rlim_cur;
            l.rlim_cur = l.rlim_max;
            if old < l.rlim_cur
                && libc::setrlimit(libc::RLIMIT_NOFILE, &l) != 0
                && cfg!(target_os = "macos")
                && old < 10240
            {
                l.rlim_cur = l.rlim_max.min(10240);
                let _ = libc::setrlimit(libc::RLIMIT_NOFILE, &l);
            }
        }
    }
}

impl Source {
    pub fn new(root: &Path, skip: &[PathBuf]) -> io::Result<Self> {
        raise_file_limit();
        // SAFETY: kqueue creates a fresh descriptor owned by the returned File.
        let fd = unsafe { libc::kqueue() };
        if fd < 0 {
            return Err(io::Error::last_os_error());
        }
        let queue = unsafe { File::from_raw_fd(fd) };
        // SAFETY: queue is open, F_SETFD takes one integer.
        if unsafe { libc::fcntl(fd, libc::F_SETFD, libc::FD_CLOEXEC) } < 0 {
            return Err(io::Error::last_os_error());
        }
        let mut source = Self {
            queue,
            root: root.into(),
            skip: skip.to_vec(),
            nodes: HashMap::new(),
            paths: HashMap::new(),
            cookies: HashMap::new(),
        };
        source.skip.push(root.join(".lfm"));
        source.install(root)?;
        Ok(source)
    }

    pub fn fd(&self) -> RawFd {
        self.queue.as_raw_fd()
    }

    fn register(&self, fd: RawFd, flags: u16, notes: u32) -> io::Result<()> {
        let change = libc::kevent {
            ident: fd as _,
            filter: libc::EVFILT_VNODE,
            flags: libc::EV_ADD | flags,
            fflags: notes,
            data: 0,
            udata: std::ptr::null_mut(),
        };
        // SAFETY: one initialized change, no output buffer.
        if unsafe {
            libc::kevent(
                self.fd(),
                &change,
                1,
                std::ptr::null_mut(),
                0,
                std::ptr::null(),
            )
        } < 0
        {
            return Err(io::Error::last_os_error());
        }
        Ok(())
    }

    // The OCaml caller keeps the file open through the wait. Closing it also
    // removes the knote on cancellation. Never infer success from a directory.
    pub fn cookie(&mut self, fd: RawFd, path: String) -> io::Result<()> {
        if path.is_empty() {
            self.cookies.remove(&fd);
        } else {
            self.register(fd, libc::EV_ONESHOT, libc::NOTE_WRITE)?;
            self.cookies.insert(fd, PathBuf::from(path));
        }
        Ok(())
    }

    fn remove(&mut self, path: &Path) {
        if let Some(node) = self.nodes.remove(path) {
            self.paths.remove(&node.file.as_raw_fd());
            if let Some(children) = node.children {
                for child in children.into_keys() {
                    self.remove(&child);
                }
            }
        }
    }

    // Watch before listing. A directory event represents its entire subtree,
    // including files written before a new directory could be watched.
    fn install(&mut self, path: &Path) -> io::Result<(u64, u64)> {
        let file = OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_EVTONLY | libc::O_NOFOLLOW)
            .open(path)?;
        let meta = file.metadata()?;
        let fd = file.as_raw_fd();
        self.register(
            fd,
            libc::EV_CLEAR,
            libc::NOTE_WRITE
                | libc::NOTE_ATTRIB
                | libc::NOTE_EXTEND
                | libc::NOTE_RENAME
                | libc::NOTE_DELETE
                | libc::NOTE_LINK
                | libc::NOTE_REVOKE,
        )?;
        self.paths.insert(fd, path.into());
        self.nodes.insert(
            path.into(),
            Node {
                file,
                children: meta.is_dir().then(HashMap::new),
            },
        );
        if meta.is_dir() {
            self.reconcile(path, &mut Vec::new())?;
        }
        Ok((meta.dev(), meta.ino()))
    }

    fn reconcile(&mut self, dir: &Path, changes: &mut Vec<PathBuf>) -> io::Result<()> {
        let mut current = HashMap::new();
        for entry in dir.read_dir()? {
            let path = entry?.path();
            if skipped(&path, &self.skip) {
                continue;
            }
            let meta = match path.symlink_metadata() {
                Err(e) if e.kind() == io::ErrorKind::NotFound => continue,
                m => m?,
            };
            let identity = (meta.dev(), meta.ino());
            if self.nodes[dir].children.as_ref().unwrap().get(&path) == Some(&identity) {
                current.insert(path, identity);
                continue;
            }
            self.remove(&path);
            // The name can be replaced between lstat and open. Remember the
            // identity of the descriptor we actually armed, so a later
            // directory event cannot mistake another inode for this one.
            let armed = if meta.is_dir() || meta.is_file() {
                match self.install(&path) {
                    Err(e) if e.kind() == io::ErrorKind::NotFound => {
                        self.remove(&path);
                        changes.push(path);
                        continue;
                    }
                    result => result?,
                }
            } else {
                identity
            };
            current.insert(path.clone(), armed);
            changes.push(path);
        }
        let old = self
            .nodes
            .get_mut(dir)
            .unwrap()
            .children
            .replace(current)
            .unwrap();
        for p in old.into_keys() {
            if !self.nodes[dir].children.as_ref().unwrap().contains_key(&p) {
                self.remove(&p);
                changes.push(p);
            }
        }
        Ok(())
    }

    pub fn take(&mut self, wait: Duration) -> io::Result<Option<Vec<PathBuf>>> {
        let timeout = libc::timespec {
            tv_sec: wait.as_secs() as _,
            tv_nsec: wait.subsec_nanos() as _,
        };
        let mut event = std::mem::MaybeUninit::uninit();
        // SAFETY: the single output slot is initialized on a positive result.
        let n = unsafe {
            libc::kevent(
                self.fd(),
                std::ptr::null(),
                0,
                event.as_mut_ptr(),
                1,
                &timeout,
            )
        };
        if n < 0 {
            let error = io::Error::last_os_error();
            if error.kind() == io::ErrorKind::Interrupted {
                return Ok(Some(Vec::new()));
            }
            return Err(error);
        }
        if n == 0 {
            return Ok(None);
        }
        let event = unsafe { event.assume_init() };
        let fd = event.ident as RawFd;
        if event.flags & libc::EV_ERROR != 0 || event.fflags & libc::NOTE_REVOKE != 0 {
            return Err(io::Error::other("lost vnode watch"));
        }
        if let Some(p) = self.cookies.remove(&fd) {
            if event.fflags & libc::NOTE_WRITE == 0 {
                return Err(io::Error::other("cookie was not written"));
            }
            return Ok(Some(vec![p]));
        }
        let path = self.paths[&fd].clone();
        let mut changes = Vec::new();
        let moved = event.fflags & (libc::NOTE_RENAME | libc::NOTE_DELETE) != 0;
        if moved {
            changes.push(path.clone());
            if path != self.root {
                self.reconcile(path.parent().unwrap(), &mut changes)?;
            }
        } else if self.nodes[&path].children.is_some() {
            if event.fflags & libc::NOTE_ATTRIB != 0 {
                changes.push(path.clone());
            }
            self.reconcile(&path, &mut changes)?;
        } else {
            changes.push(path);
        }
        Ok(Some(changes))
    }
}
