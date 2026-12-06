(** Writes a clean result: everything goes into a fresh folder beside the output, which then
    replaces the output in one rename, so a reader never sees a half-written site and a failed
    compile keeps the last good output (C9). *)

val publish :
  ?par:Lfm_par.t ->
  ?keep_rest:bool ->
  dir:string ->
  Build.output list ->
  (string list, string) result
(** With [keep_rest], files of the previous output that this run did not produce are kept,
    hard-linked. [Ok warnings]: the output is live; a warning says what cleanup could not finish. An
    output folder that is a symlink is published where it points. *)
