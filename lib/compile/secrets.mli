(** [commerce.secrets] over everything a compile would ship: every config value, and every text file
    in the output. A key in a page is reported at its template; each place once. *)

val scan :
  ?par:Lfm_par.t ->
  configs:Lfm_site.Config.t list ->
  template:(string -> string option) ->
  body:(Output.t -> string option) ->
  Output.t list ->
  Lfm_base.Diagnostic.t list
(** [template]: a page's template by its output path; [body]: a file's bytes. *)
