(** The few filesystem operations lfm needs, written once. *)

val read : string -> string option
(** A whole file; [None] when it cannot be read. *)

type stamp = { size : int; mtime : float; ctime : float; ino : int; dev : int }
(** What the filesystem says of a file without reading it: the trust lfm places in an unchanged file
    everywhere (the source digest, the image index, results kept between compiles). [ctime] changes
    whenever the file does, even when a copy keeps its mtime ([cp -p], [rsync -t]). *)

val stamp : string -> stamp option
(** [None] when the file cannot be stat'ed. *)

val stamp_of_stats : Unix.stats -> stamp
(** For a caller that has stat'ed the file already. *)

val stamp_text : stamp -> string
(** An exact text of the stamp (hex floats), for comparing and saving. *)

val stamp_of_text : string -> stamp option

val settled : now:float -> stamp -> bool
(** The file last changed more than two seconds before [now]. One changed since may change again
    within its timestamps' granularity without its stamp showing it (git's "racily clean" files): a
    result computed from it is used, never kept. *)

val write_atomic : ?through_link:bool -> ?durable:bool -> string -> string -> unit
(** Write beside the target and rename over it: readers see the old file or the new, never half. The
    parent folder is created and an existing file keeps its permissions. A symlink is replaced,
    unless [through_link]: then the file it names changes and the link stays (only for the user's
    own config files). With [durable] the bytes and the new name are on the disk before it returns,
    for what only the user has (their templates, their harness configs); lfm's own output, state and
    cache are made again when lost, and skip the cost. Raises [Sys_error] or [Unix_error] when it
    cannot be written. *)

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
