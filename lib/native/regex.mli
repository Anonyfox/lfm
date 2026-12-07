(** Pattern matching for the copy rules (section 13), through Rust's regex: Go-compatible syntax
    (flags inline, such as [(?i)]) with Unicode classes ([\p{L}]). A pattern list is compiled once
    per process; one set automaton screens each text, then only the patterns that match at all are
    run for their positions. *)

val scan :
  ?ascii:bool ->
  string list ->
  string list ->
  (((int * int) list array, string) result array, string) result
(** [scan patterns texts]: for each pattern, why it does not compile, or every match in each text as
    byte offsets, in order. One call for all. [~ascii:true] compiles without Unicode: classes, [\b]
    and case are ASCII's and a pattern may match any byte, for patterns and texts folded to ASCII
    (lib/lang/fold.ml); such a list compiles in a fraction of the time. *)
