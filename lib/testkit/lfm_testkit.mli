(** What only tests use. *)

val with_temp_dir : string -> (string -> 'a) -> 'a
(** A fresh folder in the system's temporary folder, removed afterwards. *)

val template_gen : string QCheck2.Gen.t
(** Strings built from pieces of template syntax, HTML, JS and CSS, so property tests reach the
    paths uniform random bytes never do. *)
