(** File operations only a system call can do, through lfm's own small C stub. *)

val exchange : string -> string -> (unit, string) result
(** Swaps two existing paths in one step (macOS [renamex_np] with [RENAME_SWAP], Linux [renameat2]
    with [RENAME_EXCHANGE]); readers see one or the other, never neither. An [Error] where the
    system or filesystem cannot: then the caller renames twice. *)
