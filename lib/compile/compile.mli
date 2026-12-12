(** [lfm compile], end to end (section 7): each target discovered; targets inside one site merged
    into one run; the site locked, compiled, and published only when it has no errors; the image
    cache swept after a full build. *)

type summary = {
  pages : int;  (** Pages compiled: the ones in scope. *)
  deliverables : Build.deliverable list;
      (** Each deliverable built for them (6.6): kind, name, and each edition with its pages. *)
  findings : Lfm_base.Diagnostic.t list;
  published : string list;  (** The output folders written. *)
  encoded : int;  (** Image files encoded now (6.4). *)
  encode_seconds : float;  (** Time spent encoding them. *)
  hinted : int;  (** Images given loading hints ({!Build.result}). *)
  sized : int;  (** Images given their width and height ({!Build.result}). *)
  critical : int;  (** Pages given critical CSS ({!Build.result}). *)
  briefs : Brief.page list;  (** Each page's research, concept and phase (section 12). *)
  lighthouse : (string * Lfm_check.Lighthouse.scores) list;
      (** Each page's Lighthouse scores (6.5). *)
  scored : Build.scored list;  (** Each page by its path, with its intensity and scores. *)
}

type next = {
  phase : string;  (** [fix], [research], [design], [implementation], [deploy] or [init]. *)
  skill : string option;  (** The skill that covers the step. *)
  pages : string list;  (** The pages it is about, by path; [[]] for all. *)
  text : string;  (** The step, as the report's next line says it. *)
}

val unfinished : summary -> Brief.page option
(** The page in the earliest phase short of built, if any: research, design and implementation come
    before a page is done, whatever its findings. [--strict-warnings] and the agent's Stop gate hold
    to it. *)

val pending : summary -> [ `Deliverable of string | `Page of Brief.page ] option
(** What stands between the project and done: a deliverable still being made (a book being written,
    by its kind), else the page {!unfinished} names, unless a finished book is the product, which
    needs no page. The agent's Stop gate and [--strict-warnings] hold to it. *)

val next : summary -> next
(** Errors first; then the earliest phase a page in scope is in (research while it has no research
    or research findings, design without its own concept.md, implementation while page.html is the
    starter); then warnings; then deploying. *)

val next_json : next -> Lfm_base.Json.t

val progress : summary -> string
(** Where the research of the first page in the research phase stands against its minimums, or [""]:
    ["research 42/60 voices · 4/5 platforms · 8/12 peers"]. *)

val targets :
  ?par:Lfm_par.t ->
  ?on_wait:(unit -> unit) ->
  ?around:(Lfm_site.Discover.project -> (unit -> summary) -> summary) ->
  string list ->
  summary
(** [on_wait] is called once when another compile holds a site's lock; [around] wraps each project's
    compile (the agent service records its verdict there). *)

val projects : string list -> (Lfm_site.Discover.project, Lfm_base.Diagnostic.t list) result list
(** The projects the targets name, targets in one site merged, in mention order. *)

val one : par:Lfm_par.t -> on_wait:(unit -> unit) -> Lfm_site.Discover.project -> summary
(** One project compiled under its lock, published when it has no errors. *)

val held : par:Lfm_par.t -> Lfm_site.Discover.project -> summary
(** [one] for a caller that already holds the project's {!Lock}. *)

val root_of : Lfm_site.Discover.project -> string
(** The folder a project's lock, state and output belong to. *)

val locked_out : Lock.failure -> summary
(** A lock that could not be taken, as the finding [lfm compile] reports. *)

val lighthouse_line : (string * Lfm_check.Lighthouse.scores) list -> string option
(** [lighthouse  performance 97 · accessibility 100 · best practices 100 · seo 100]: one page's
    scores; for several, each category's lowest and, after [lowest:], the page with the lowest of
    them. [None] without scores. *)

val lighthouse_json : (string * Lfm_check.Lighthouse.scores) list -> Lfm_base.Json.t
(** Every page's scores and metrics, for [--json]. *)
