(** The files of one Word document set or PowerPoint deck set. *)

val load :
  par:Lfm_par.t ->
  kind:Plan.kind ->
  source:Lfm_base.Rule.t ->
  concept:Lfm_base.Rule.t ->
  dir:string ->
  read:(key:string -> lang:string -> file:string -> string -> 'a * Lfm_lang.Markdown.problem list) ->
  output:('a -> string option) ->
  add:(Lfm_base.Diagnostic.t -> unit) ->
  Plan.planned list ->
  string list * 'a list * bool
(** Languages, parsed files in plan order followed by extras per language, and whether unreadable
    files, parse errors or duplicate names prevent a build. [output] supplies the name within the
    language's ZIP, or [None] for an untitled file. Findings go to [add] in discovery, plan, parse
    and collision order. *)
