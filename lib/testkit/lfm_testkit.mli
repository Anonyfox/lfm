(** What only tests use. *)

val with_temp_dir : string -> (string -> 'a) -> 'a
(** A fresh folder in the system's temporary folder, removed afterwards. *)

val unzip : string -> (string * string) list option
(** An archive's files by path, as the system's [unzip] extracts them (it checks every CRC); [None]
    when it refuses the archive. Costs a process, about 10 ms. *)

val template_blocks : string list
(** The complete blocks used by the generator. Each must render in the differential fixtures. *)

val template_gen : string QCheck2.Gen.t
(** Strings built from pieces of template syntax, HTML, JS and CSS, so property tests reach the
    paths uniform random bytes never do. *)
