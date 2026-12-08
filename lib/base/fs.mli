(** The few filesystem operations lfm needs, written once. *)

val read : string -> string option
(** A whole file; [None] when it cannot be read. *)

type stamp = { size : int; mtime : float; ino : int }
(** What the filesystem says of a file without reading it: size, modification time and inode. The
    trust lfm places in an unchanged file everywhere (the source digest, cached results). *)

val stamp : string -> stamp option
(** [None] when the file cannot be stat'ed. *)

val write_atomic : string -> string -> unit
(** Write beside the target and rename over it: readers see the old file or the new, never half. The
    parent folder is created. Raises [Sys_error] when it cannot be written. *)

val mkdir_p : string -> unit
(** The folder and its missing parents. Raises [Sys_error] when one cannot be made. *)

val exchange : string -> string -> (unit, string) result
(** Swaps two existing paths in one step (macOS [renamex_np] with [RENAME_SWAP], Linux [renameat2]
    with [RENAME_EXCHANGE]); readers see one or the other, never neither. An [Error] where the
    system or filesystem cannot: then the caller renames twice. *)

val rm_rf : string -> unit
(** The file or folder and everything in it; nothing when it does not exist, or where a part
    vanished meanwhile. Raises [Unix.Unix_error] or [Sys_error] when something cannot be removed
    (permissions, a busy mount): callers report it. *)

val files_under : ?follow:bool -> ?enter:(string -> bool) -> string -> string list
(** Every file under a folder, as paths relative to it, sorted; FIFOs, sockets and devices are left
    out. With [follow], symlinks are followed (each folder walked once); without, a symlink is
    listed as an entry of its own; the folder given is followed either way. A folder [enter] refuses
    (given its relative path) is listed as an entry instead of walked. *)

val absolute : ?cwd:string -> string -> string
(** An absolute, normalised path: relative to [cwd] (default: the working folder), with ["."],
    [".."] and repeated or trailing slashes resolved lexically. The strings lfm resolves and the
    strings engines report then agree. *)

val is_under : dir:string -> string -> bool
(** The path is the folder itself or inside it (both absolute and normalised). *)

val relative : base:string -> string -> string
(** [p] relative to the folder [base] when it lies inside it, otherwise [p] unchanged. *)
