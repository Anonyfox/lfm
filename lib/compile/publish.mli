(** Writes a clean result (C9): the new output is built in a folder of its own, and the live output
    is not touched until the new one is complete. Then the new folder takes its place: in one atomic
    exchange where the system can, else in two renames; inside an output folder that is a mount
    point, entry by entry. A failure at any step leaves the last good output. *)

type failure =
  | Changed of string
      (** A file the compile took from disk was written since: nothing was published, the output is
          the last good one, and compiling again ships what the checks then read. *)
  | Failed of string  (** The output could not be written; the last good output is live. *)

val publish :
  ?par:Lfm_par.t ->
  ?keep_rest:bool ->
  ?spare:string ->
  dir:string ->
  Build.output list ->
  (string list, failure) result
(** With [keep_rest], files of the previous output that this run did not produce are kept,
    hard-linked. [Ok warnings]: the output is live; a warning says what cleanup could not finish. An
    output folder that is a symlink is published where it points.

    With [spare] (a path in the project's .lfm/ folder), the output it replaces is kept there and
    the next output is built in it: only files that changed are written and only files no longer
    produced removed, then the two are exchanged. A manifest beside it says what it holds; a file
    changed by anything else since is written again. Where the spare cannot be exchanged with the
    output (a mount point, another device), the output is built fresh beside it, as without. *)
