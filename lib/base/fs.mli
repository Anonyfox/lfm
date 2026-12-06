(** The few filesystem operations lfm needs, written once. *)

val read : string -> string option
(** A whole file; [None] when it cannot be read. *)

val write_atomic : string -> string -> unit
(** Write beside the target and rename over it: readers see the old file or the new, never half. The
    parent folder is created. Raises [Sys_error] when it cannot be written. *)

val mkdir_p : string -> unit
(** The folder and its missing parents. Raises [Sys_error] when one cannot be made. *)

val rm_rf : string -> unit
(** The file or folder and everything in it; nothing when it does not exist. *)

val files_under : ?follow:bool -> string -> string list
(** Every file under a folder, as paths relative to it, sorted; FIFOs, sockets and devices are left
    out. With [follow], symlinks are followed (each folder walked once); without, a symlink is
    listed as an entry of its own. *)

val absolute : ?cwd:string -> string -> string
(** An absolute, normalised path: relative to [cwd] (default: the working folder), with ["."],
    [".."] and repeated or trailing slashes resolved lexically. The strings lfm resolves and the
    strings engines report then agree. *)

val is_under : dir:string -> string -> bool
(** The path is the folder itself or inside it (both absolute and normalised). *)

val relative : base:string -> string -> string
(** [p] relative to the folder [base] when it lies inside it, otherwise [p] unchanged. *)

val with_temp_dir : string -> (string -> 'a) -> 'a
(** A fresh folder in the system's temporary folder, removed afterwards: for tests. *)
