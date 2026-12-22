//! An engine resolves logical URLs, the caller provides the bytes.
//! Missing files and denied links are final answers too.
use crate::util::{Blob, Frame, lock};
use serde::Deserialize;
use std::collections::{BTreeSet, HashMap};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

#[derive(Deserialize)]
pub struct Input {
    data: Option<Blob>,
    #[serde(default)]
    outside: bool,
}
pub type Inputs = HashMap<PathBuf, Input>;

#[derive(Default)]
pub struct Resources {
    files: HashMap<PathBuf, (bool, Option<Vec<u8>>)>,
    need: Mutex<BTreeSet<PathBuf>>,
}

impl Resources {
    pub fn new(inputs: Inputs, frame: &Frame) -> Result<Self, String> {
        let mut r = Self::default();
        for (path, input) in inputs {
            let bytes = input.data.map(|b| frame.blob(b).map(<[u8]>::to_vec)).transpose()?;
            r.files.insert(path, (input.outside, bytes));
        }
        Ok(r)
    }
    pub fn outside(&self, path: &Path) -> bool {
        matches!(self.files.get(path), Some((true, _)))
    }
    pub fn get(&self, path: &Path) -> Option<&[u8]> {
        match self.files.get(path) {
            Some((_, data)) => data.as_deref(),
            None => {
                lock(&self.need).insert(path.to_owned());
                None
            }
        }
    }
    /// Whether a file was asked for that the caller has to provide.
    pub fn waiting(&self) -> bool { !lock(&self.need).is_empty() }
    pub fn pending(&self) -> Option<serde_json::Value> {
        let files = lock(&self.need);
        (!files.is_empty()).then(|| serde_json::json!({"need": *files}))
    }
}
