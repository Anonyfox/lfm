//! Tests of css.rs, kept apart from its code so editing them changes no archive key.
use super::normalize;
use std::path::Path;

#[test]
fn normalize_resolves_dots_by_the_path_alone() {
    assert_eq!(normalize(Path::new("/s/a/./b/../c.css")), Path::new("/s/a/c.css"));
    assert_eq!(normalize(Path::new("/s/../../x.css")), Path::new("/x.css"));
    assert_eq!(normalize(Path::new("a/./b.css")), normalize(Path::new("a/b.css")));
}
