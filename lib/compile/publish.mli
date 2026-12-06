(** Writes a clean result (C9): everything goes into a fresh folder, and the live output is not
    touched until the new one is complete. Then the new folder takes its place: in one atomic
    exchange where the system can, else in two renames; inside an output folder that is a mount
    point, entry by entry. A failure at any step leaves the last good output. *)

val publish :
  ?par:Lfm_par.t ->
  ?keep_rest:bool ->
  dir:string ->
  Build.output list ->
  (string list, string) result
(** With [keep_rest], files of the previous output that this run did not produce are kept,
    hard-linked. [Ok warnings]: the output is live; a warning says what cleanup could not finish. An
    output folder that is a symlink is published where it points. *)
