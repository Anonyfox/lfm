//! Runtime-free Fs binding for pre-startup routing and OS subscriptions.
//! Only metadata and event handles cross this boundary.
use std::ffi::{CStr, CString, OsStr, c_char};
use std::io;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

#[derive(Default)]
#[repr(C)]
pub struct Identity {
    pub dev: u64,
    pub ino: u64,
    kind: i32,
}
impl Identity {
    pub fn is_dir(&self) -> bool {
        self.kind == 1
    }
    #[cfg(target_os = "macos")]
    pub fn is_file(&self) -> bool {
        self.kind == 2
    }
}

unsafe extern "C" {
    fn lfm_fs_canonical(path: *const c_char) -> *mut c_char;
    fn lfm_fs_identity(path: *const c_char, follow: i32, out: *mut Identity) -> i32;
}

fn name(path: &Path) -> io::Result<CString> {
    Ok(CString::new(path.as_os_str().as_bytes())?)
}

pub fn canonical(path: &Path) -> io::Result<PathBuf> {
    // SAFETY: Fs returns a fresh, malloc-owned NUL-terminated path on success.
    unsafe {
        let p = lfm_fs_canonical(name(path)?.as_ptr());
        if p.is_null() {
            return Err(io::Error::last_os_error());
        }
        let result = PathBuf::from(OsStr::from_bytes(CStr::from_ptr(p).to_bytes()));
        libc::free(p.cast());
        Ok(result)
    }
}

pub fn identity(path: &Path, follow: bool) -> io::Result<Identity> {
    let mut out = Identity::default();
    // SAFETY: valid path and writable repr(C) output for the whole call.
    if unsafe { lfm_fs_identity(name(path)?.as_ptr(), follow.into(), &mut out) } < 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(out)
}

#[cfg(target_os = "macos")]
pub mod events {
    use super::*;
    use std::ffi::c_void;
    use std::os::fd::{FromRawFd, OwnedFd};
    unsafe extern "C" {
        fn lfm_fs_vnode(path: *const c_char, out: *mut Identity) -> i32;
        fn lfm_fs_children(
            path: *const c_char,
            ctx: *mut c_void,
            visit: extern "C" fn(*mut c_void, *const c_char),
        ) -> i32;
    }

    pub fn vnode(path: &Path) -> io::Result<(OwnedFd, Identity)> {
        let mut out = Identity::default();
        // SAFETY: Fs borrows path and out and transfers one fresh fd on success.
        let fd = unsafe { lfm_fs_vnode(name(path)?.as_ptr(), &mut out) };
        if fd < 0 {
            return Err(io::Error::last_os_error());
        }
        Ok((unsafe { OwnedFd::from_raw_fd(fd) }, out))
    }

    pub fn children(path: &Path) -> io::Result<Vec<PathBuf>> {
        extern "C" fn visit(ctx: *mut c_void, p: *const c_char) {
            // SAFETY: synchronous, non-overlapping callbacks borrow this Vec
            // and the NUL-terminated name until the callback returns.
            unsafe {
                let v = &mut *ctx.cast::<Vec<PathBuf>>();
                v.push(PathBuf::from(OsStr::from_bytes(
                    CStr::from_ptr(p).to_bytes(),
                )));
            }
        }
        let mut v = Vec::new();
        // SAFETY: both borrows remain live until all callbacks finish.
        if unsafe { lfm_fs_children(name(path)?.as_ptr(), (&raw mut v).cast(), visit) } < 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(v)
    }
}
