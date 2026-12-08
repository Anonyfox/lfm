(** The research checks (section 12). A layer is one folder of research files: a site root's
    [_research/] or a page's [research/]. Each layer's files are checked for format and substance
    where they are; the minimums, the balance rules and the summary judge the research a page stands
    on: its site's layer and its own together. *)

val format : Lfm_base.Rule.t
val substance : Lfm_base.Rule.t
val balance : Lfm_base.Rule.t

type layer = {
  layer : Research.layer;
  dir : string;  (** The folder of the files, as findings name it. *)
  voices : Research.voices option;  (** [None]: the file is absent. *)
  competitors : Research.competitors option;
}

val read :
  today:Day.t ->
  layer:Research.layer ->
  dir:string ->
  ?voices:string ->
  ?competitors:string ->
  unit ->
  layer * Lfm_base.Diagnostic.t list
(** A layer from the texts of its files: the parse, and the findings of the files themselves. *)

val strays : dir:string -> string list -> Lfm_base.Diagnostic.t list
(** Files in a research folder besides its two: never read, so a format finding each. *)

type stack = { site : layer option; page : layer }
(** The research one page stands on: its site's layer, when it is in a site, and its own. *)

val stands_on : stack -> Lfm_base.Diagnostic.t list
(** Its minimums and balance, reported in the nearest file that has a batch (the page's before the
    site's), and the page's repeats of its site's research. *)

type summary = {
  shortfalls : string list;
  voices : int;
  peers : int;
  batches : int;
  platforms : (string * int) list;  (** By voice count, largest first. *)
  dated : int;
  oldest : Day.t option;
  newest : Day.t option;
  recent : int;  (** Voices posted within a year of the latest fetch. *)
  latest : Day.t option;  (** The latest batch. *)
}

val summary : stack -> summary
val empty : summary -> bool
