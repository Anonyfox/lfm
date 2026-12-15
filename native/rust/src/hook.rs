//! Site discovery for installed hooks. The binary can answer an unrelated
//! tool before starting OCaml. The full command uses this same route.
use crate::platform;
use serde_json::Value;
use std::io::Read;
use std::path::{Component, Path, PathBuf};
use std::sync::OnceLock;

fn absolute(cwd: &Path, file: &str) -> PathBuf {
    let mut path = PathBuf::new();
    for c in cwd.join(file).components() {
        match c {
            Component::ParentDir => { path.pop(); }
            Component::CurDir => {}
            _ => path.push(c),
        }
    }
    path
}

fn root(dir: &Path) -> Option<PathBuf> {
    let mut page = None;
    for d in dir.ancestors() {
        if platform::identity(&d.join("lfm-root.json"), true).is_ok() {
            return Some(platform::canonical(d).unwrap_or_else(|_| d.to_owned()));
        }
        if page.is_none() && platform::identity(&d.join("lfm.json"), true).is_ok() { page = Some(d); }
    }
    page.map(|d| platform::canonical(d).unwrap_or_else(|_| d.to_owned()))
}

// Literal shell words select sites, never exact writes. No evaluation.
fn shell_paths(cmd: &str, mut add: impl FnMut(&str)) {
    let mut quote = None;
    let mut escaped = false;
    let mut word = String::new();
    let mut flush = |w: &mut String| {
        if (w == ".." || w.contains('/')) && !w.contains("://") { add(w); }
        w.clear();
    };
    for c in cmd.chars() {
        match c {
            _ if escaped => { word.push(c); escaped = false; }
            '\\' if quote != Some('\'') => escaped = true,
            _ if quote == Some(c) => quote = None,
            _ if quote.is_some() => word.push(c),
            '\'' | '"' => quote = Some(c),
            ' ' | '\n' | '\t' | ';' | '&' | '|' | '(' | ')' | '<' | '>' | '=' => flush(&mut word),
            _ => word.push(c),
        }
    }
    flush(&mut word);
}

type Route = (Vec<PathBuf>, Vec<PathBuf>, Option<String>);

fn route(j: &Value) -> Option<Route> {
    let here = std::env::current_dir().ok()?;
    let cwd = ["/cwd", "/workspace_roots/0", "/workspaceRoots/0"].iter()
        .find_map(|k| j.pointer(k)?.as_str().filter(|s| !s.is_empty()))
        .map_or_else(|| here.clone(), |d| absolute(&here, d));
    let mut files = vec![];
    let mut add = |name: &str| {
        if name.is_empty() { return; }
        let mut path = absolute(&cwd, name);
        if let (Some(dir), Some(file)) = (path.parent(), path.file_name())
            && let Ok(parent) = platform::canonical(dir) { path = parent.join(file); }
        files.push(path);
    };
    let mut command = None;
    for key in ["/tool_input", "/toolInput", "/postToolUse/parameters", "/preToolUse/parameters", "/tool_args", ""] {
        let Some(obj) = j.pointer(key) else { continue; };
        let mut item = |v: &Value| {
            if let Some(s) = v.as_str() { add(s); }
            for k in ["file_path", "filePath", "path", "absolute_path", "notebook_path"] {
                if let Some(s) = v[k].as_str() { add(s); }
            }
        };
        if obj.is_object() { item(obj); }
        for k in ["files", "edits", "file_paths"] {
            if let Some(items) = obj[k].as_array() {
                for v in items { item(v); }
            }
        }
        if command.is_none() {
            command = ["command","cmd"].iter().find_map(|k| obj[*k].as_str().filter(|s| !s.is_empty()));
        }
    }
    if j["tool_name"] == "apply_patch" && let Some(s) = j["tool_input"]["input"].as_str() {
        for line in s.lines() {
            for prefix in ["*** Update File: ", "*** Add File: ", "*** Delete File: ", "*** Move to: "] {
                if let Some(path) = line.strip_prefix(prefix) { add(path.trim()); }
            }
        }
    }
    if let Some(cmd) = command { shell_paths(cmd, add); }
    files.sort();
    files.dedup();
    let mut dirs = vec![];
    if command.is_some() || files.is_empty() { dirs.push(cwd); }
    for f in &files {
        dirs.push(if platform::identity(f, true).is_ok_and(|s| s.is_dir()) { f.clone() } else { f.parent()?.to_owned() });
    }
    dirs.sort();
    dirs.dedup();
    let mut roots: Vec<_> = dirs.iter().filter_map(|d| root(d)).collect();
    roots.sort();
    roots.dedup();
    if command.is_some() { files.clear(); }
    Some((files, roots, command.map(str::to_owned)))
}

static INPUT: OnceLock<Vec<u8>> = OnceLock::new();

#[unsafe(no_mangle)]
pub extern "C" fn lfm_hook_outside() -> bool {
    let input = INPUT.get_or_init(|| {
        let mut bytes = vec![];
        let _ = std::io::stdin().read_to_end(&mut bytes);
        bytes
    });
    let Ok(j) = serde_json::from_slice::<Value>(input) else { return false; };
    // Session start/end and stop can have work even outside the checkout.
    let tool = ["hook_event_name","hookEventName","event_name","event"].iter()
        .find_map(|k| j[*k].as_str());
    if !matches!(tool, None | Some("PreToolUse" | "PostToolUse" | "preToolUse" | "postToolUse"
        | "BeforeTool" | "AfterTool" | "before_tool" | "after_tool")) { return false; }
    route(&j).is_some_and(|(_, sites, _)| sites.is_empty())
}

#[unsafe(no_mangle)]
pub extern "C" fn lfm_hook_input(len: &mut usize) -> *const u8 {
    if let Some(input) = INPUT.get() {
        *len = input.len();
        input.as_ptr()
    } else { std::ptr::null() }
}

#[unsafe(no_mangle)]
pub extern "C" fn lfm_hook_targets(ptr: *const u8, len: usize, out_len: &mut usize) -> *mut u8 {
    // SAFETY: OCaml holds the string and its runtime lock for this call.
    let bytes = unsafe { std::slice::from_raw_parts(ptr, len) };
    let answer = serde_json::from_slice::<Value>(bytes).ok().and_then(|j| route(&j))
        .and_then(|r| serde_json::to_vec(&r).ok()).unwrap_or_default().into_boxed_slice();
    *out_len = answer.len();
    Box::into_raw(answer).cast()
}
