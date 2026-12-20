//! One .docx path per line in; one JSON line out per path: `{"text": …}` with the body's text as
//! rdocx reads it (paragraphs and table cells in order), or `{"error": …}` when rdocx refuses the
//! package. Only refusals are data; transport failures are fatal.
use serde_json::json;
use std::io::{self, BufRead, Write};

fn main() -> io::Result<()> {
    let mut out = io::stdout().lock();
    for path in io::stdin().lock().lines() {
        #[expect(
            clippy::disallowed_methods,
            reason = "a test tool outside lfm: its input is the file a test names"
        )]
        let bytes = std::fs::read(path?)?;
        let answer = match rdocx::Document::from_bytes(&bytes) {
            Ok(document) => json!({ "text": document.text() }),
            Err(error) => json!({ "error": error.to_string() }),
        };
        serde_json::to_writer(&mut out, &answer)?;
        writeln!(out)?;
        out.flush()?;
    }
    Ok(())
}
