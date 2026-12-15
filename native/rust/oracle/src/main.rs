//! One JSON line per request and response. Embedded newlines and NULs are
//! JSON escapes. Only rendering errors are data, transport failures are fatal.
use minijinja::{AutoEscape, Environment, UndefinedBehavior};
use serde_json::{Value, json};
use std::io::{self, BufRead, Write};

fn main() -> io::Result<()> {
    let mut env = Environment::new();
    env.set_auto_escape_callback(|_| AutoEscape::None);
    env.set_undefined_behavior(UndefinedBehavior::Strict);
    env.set_keep_trailing_newline(true);
    // The rejection corpus includes a printable with 100 million loop
    // iterations. Exhaustion on any accepted input fails the comparison.
    env.set_fuel(Some(100_000));
    let mut out = io::stdout().lock();
    for line in io::stdin().lock().lines() {
        let (source, context): (String, Value) = serde_json::from_str(&line?)?;
        let response = match env.render_str(&source, context) {
            Ok(text) => json!({"output": text}),
            Err(err) => json!({"error": err.to_string()}),
        };
        serde_json::to_writer(&mut out, &response)?;
        writeln!(out)?;
        out.flush()?;
    }
    Ok(())
}
