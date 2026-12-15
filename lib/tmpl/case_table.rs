// OCaml data generated from the pinned Rust standard library, independently
// of the engine archive. No crate or platform locale is involved.
fn main() {
    println!("let mappings = [|");
    let mut classes = Vec::new();
    for c in char::MIN..=char::MAX {
        let lower = c.to_lowercase();
        let upper = c.to_uppercase();
        if !lower.clone().eq([c]) || !upper.clone().eq([c]) {
            let lower: String = lower.collect();
            let upper: String = upper.collect();
            println!("({}, \"{}\", \"{}\");", c as u32, lower, upper);
        }
        // Final_Sigma is the sole context-sensitive default case mapping.
        // Query its two Unicode properties without a second Unicode database:
        // a cased letter always makes the sigma final, a case-ignorable
        // character passes the preceding letter's state through unchanged.
        let class = if format!("{c}Σ").to_lowercase().ends_with('ς') {
            "Cased"
        } else if format!("A{c}Σ").to_lowercase().ends_with('ς') {
            "Ignorable"
        } else {
            "Other"
        };
        if classes.last().is_none_or(|&(_, prev)| prev != class) {
            classes.push((c as u32, class));
        }
    }
    println!("|]\ntype class_ = Cased | Ignorable | Other\nlet classes = [|");
    for (cp, class) in classes {
        println!("({cp}, {class});");
    }
    println!("|]");
}
