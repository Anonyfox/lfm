(** Writes a clean result: everything goes into a fresh folder beside the output, which then
    replaces the output in one rename, so a reader never sees a half-written site and a failed
    compile keeps the last good output (C9). *)

val publish :
  ?par:Lfm_par.t -> ?keep_rest:bool -> dir:string -> Build.output list -> (unit, string) result
(** With [keep_rest], files of the previous output that this run did not produce are kept,
    hard-linked. *)
