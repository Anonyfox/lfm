(** ZIP archives, stored (PDFs and JPEGs are compressed already), reproducible: names sorted, one
    fixed time. What shops take when they limit the number of files. *)

val store : (string * string) list -> string
(** [store files]: each (name, bytes) once, by name. *)

val crc32 : string -> int32
