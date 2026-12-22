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
(** The saved stamp, or [None] for malformed text. *)

val settled : now:float -> stamp -> bool
(** The file last changed more than two seconds before [now]. One changed since may change again
    within its timestamps' granularity without its stamp showing it (git's "racily clean" files): a
    result computed from it is used, never kept. *)

val clock : unit -> float
(** Now, as files are stamped: a file written after it is never stamped earlier. Not so with
    [Unix.gettimeofday], which on Linux runs a few milliseconds ahead of the stamps. *)

val read_age : now:float -> stamp -> [ `Settled | `Recent | `Racy ]
(** [let age = read_age ~now] captures the run's start, by {!clock}, on this filesystem. A recent
    read needs a digest. A racy read may have changed during the run. *)

val write_atomic : ?readonly:bool -> ?through_link:bool -> ?durable:bool -> string -> string -> unit
(** Write beside the target and rename over it: readers see the old file or the new, never half.
    With [readonly], remove write bits before installing an immutable cache entry. The parent folder
    is created and an existing file keeps its permissions. A symlink is replaced, unless
    [through_link]: then the file it names changes and the link stays (only for the user's own
    config files). With [durable] the bytes and the new name are on the disk before it returns, for
    what only the user has (their templates, their harness configs); lfm's own output, state and
    cache are made again when lost, and skip the cost. Raises [Sys_error] or [Unix_error] when it
    cannot be written. *)

val mkdir_p : string -> unit
(** The folder and its missing parents. Raises [Sys_error] when one cannot be made. *)

val rm_rf : string -> unit
(** The file or folder and everything in it; nothing when it does not exist, or where a part
    vanished meanwhile. Raises [Unix.Unix_error] or [Sys_error] when something cannot be removed
    (permissions, a busy mount): callers report it. *)

val entries : string -> string list
(** The names in a folder, sorted; none when it cannot be read. *)

(** What a folder entry is: with [follow], a symbolic link is what it points to. *)
type kind = File | Dir | Link | Other

type entry = { name : string; kind : kind; stamp : stamp }

val list : ?follow:bool -> string -> entry list option
(** A folder's entries with their stamps, in one call ([follow] by default); [None] when the folder
    cannot be read. An entry that cannot be stated is left out; a folder's size may be 0. *)

val walk :
  ?visit:(string -> entry list option -> unit) ->
  ?follow:bool ->
  ?enter:(string -> bool) ->
  string ->
  (string * entry) list
(** [files_under] with each path's entry: its stamp as {!stamp} would give it, without stating the
    file again. [visit] sees each listing before links are followed. *)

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

val read_exn : string -> string
(** Read the whole file, raising [Sys_error] when it cannot be read. *)

val digest : ?stamp:stamp -> string -> Digest.t
(** The MD5 of a file's content, read in pieces, unobserved; [stamp] when the caller knows it. Kept
    for the process under a settled stamp, so later callers do not read the file again. Raises
    [Sys_error] when it cannot be read. *)

val identity : string -> (int * int) option
(** The device and inode of the target, or [None] if the lookup failed. *)

val stat : string -> Unix.stats
(** The target’s metadata, recording the lookup even when it raises [Unix.Unix_error]. *)

val exists : string -> bool
(** Whether the path resolves to an entry, following links. *)

val directory : string -> bool
(** Whether the path resolves to a folder. A failed lookup gives [false]. *)

val realpath : string -> string
(** The absolute path with links resolved. Raises [Unix.Unix_error] on failure. *)

val temporary : string -> bool
(** Whether this name is an editor’s temporary or backup file. *)

(** The inputs observed by a stage, including unsuccessful lookups. A directory listing depends on
    names and kinds. A consumer of an entry's contents also reads the entry itself. *)
type observation =
  | Lookup of stamp option
  | Contents of stamp * string
  | Identity of (int * int) option
  | Names of string list
  | Listing of bool * (string * kind) list option
  | Real of string option

val listing : entry list option -> (string * kind) list option
(** The sorted names and kinds a listing depends on. [None] for an unreadable folder. *)

val observing : unit -> (string -> observation -> unit) option
(** The calling thread’s recorder, or [None] when reads are unobserved. *)

val observing_with : (string -> observation -> unit) option -> (unit -> 'a) -> 'a
(** Run with this recorder ([None] suspends recording), then restore the previous one. *)

val install : string -> string -> unit
(** Install immutable bytes atomically before they can be hard-linked into output. *)

val with_memory : (string * string) list -> (unit -> 'a) -> 'a
(** Isolate this thread in a fresh filesystem seeded by the given names and bytes. A miss never
    falls back to disk. Nested scopes restore their predecessor even on exceptions. *)

val with_temp_tree : string -> (string -> 'a) -> 'a
(** Run a test with an empty, unique folder in memory. *)

val inherit_backend : unit -> (unit -> 'a) -> 'a
(** Capture the calling filesystem for a worker. *)

val fixture_tree : string -> (unit -> 'a) -> 'a
(** [let run = fixture_tree dir] snapshots the files under [dir] once, on first use. Each [run f]
    starts with those bytes in an independent in-memory tree. *)

(** File operations only a system call can do, through lfm's own small C stub. *)

val exchange : string -> string -> (unit, string) result
(** Swaps two existing paths in one step (macOS [renamex_np] with [RENAME_SWAP], Linux [renameat2]
    with [RENAME_EXCHANGE]); readers see one or the other, never neither. An [Error] where the
    system or filesystem cannot: then the caller renames twice. *)

val lstat : string -> Unix.stats
(** Inspect a link itself, for snapshot validation and cache collection only. Like the validation
    itself this is outside read recording. *)

val unlink : string -> unit
(** Remove one file without following links. *)

val entropy : int -> string
(** System randomness for unguessable links. *)

val with_cookie : string -> register:(Unix.file_descr -> string -> bool) -> (unit -> bool) -> bool
(** Exclusively create a watcher cookie. Arm before writing and unregister (empty name) before
    closing and removing the file on every exit. Requires disk. *)
