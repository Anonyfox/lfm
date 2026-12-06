(** What only tests use. *)

val with_temp_dir : string -> (string -> 'a) -> 'a
(** A fresh folder in the system's temporary folder, removed afterwards. *)
