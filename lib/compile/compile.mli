(** [lfm compile], end to end (section 7): each target discovered; targets inside one site merged
    into one run; the site locked, compiled, and published only when it has no errors; the image
    cache swept after a full build. *)

type brief = {
  path : string;
  phase : Brief.phase;
  in_site : bool;
  stores_only : bool;
  empty : bool;
  progress : string;
  data : Lfm_base.Json.t;
}
(** A page’s part of the report. The parsed concept and research stay in the compiler. *)

type file = { name : string; bytes : int; sha256 : string }
(** A file of a published output: its path inside the output folder, its size and its SHA-256. *)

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
  tagged : int;  (** Links given query parameters by [linkParams] ({!Build.result}). *)
  feeds : int;  (** Atom feeds written ({!Build.result}). *)
  briefs : brief list;  (** Each page's research, concept and phase (section 12). *)
  pages_seen : Lfm_check.Site.page list;  (** Each page's Lighthouse scores (6.5). *)
  scored : Build.scored list;  (** Each page by its path, with its intensity and scores. *)
  files : (string * file list) list;
      (** Asked for with [manifest]: the output folder written, with every file in it as published
          (the deployment manifest). *)
}

type next = {
  phase : string;
      (** [fix], [research], [design], [implementation], [compile], [deploy] or [init]. *)
  skill : string option;  (** The skill that covers the step. *)
  pages : string list;  (** The pages it is about, by path; [[]] for all. *)
  text : string;  (** The step, as the report's next line says it. *)
}

val pending : summary -> [ `Deliverable of string | `Page of brief ] option
(** What stands between the project and done: a deliverable still being made (a book being written,
    by its kind), else the page in the earliest phase short of built (research, design and
    implementation come before a page is done, whatever its findings), unless a finished book is the
    product, which needs no page. The agent's Stop gate and [--strict-warnings] hold to it. *)

val next : summary -> next
(** Errors first; then the earliest phase a page in scope is in (research while it has no research
    or research findings, design without its own concept.md, implementation while page.html is the
    starter); then warnings; then deploying. *)

val next_json : next -> Lfm_base.Json.t
(** The next step, including the phase, skill and pages, for [--json]. *)

val progress : summary -> string
(** Where the research of the first page in the research phase stands against its minimums, or [""]:
    ["research 42/60 voices · 4/5 platforms · 8/12 peers"]. *)

val scoped : ?manifest:bool -> par:Lfm_par.t -> root:string -> string list -> summary
(** Compile targets under dev's existing lock on [root]. *)

val targets :
  ?par:Lfm_par.t ->
  ?manifest:bool ->
  ?profile:string ->
  ?on_wait:(unit -> unit) ->
  ?around:(Lfm_site.Discover.project -> (unit -> summary) -> summary) ->
  string list ->
  summary
(** [on_wait] is called once when another compile holds a site's lock; [around] wraps each project's
    compile (the agent service records its verdict there). [profile] builds that profile into its
    own folders ({!Build.output_dir}). *)

val add : summary -> summary -> summary
(** Combine independent projects in command-line order. *)

val no_work : summary
(** An empty report, before any project ran. *)

val held :
  ?publish:bool ->
  ?manifest:bool ->
  ?schedule:Schedule.t ->
  ?preview:(Build.preview -> unit) ->
  ?profile:string ->
  par:Lfm_par.t ->
  Lfm_site.Discover.project ->
  summary
(** One project compiled, published when it has no errors, for a caller that already holds the
    project's {!Lock}. [publish=false] checks without replacing a running preview. [preview]
    receives the in-memory build before publication. [schedule] orders work in dev. [manifest] lists
    the published output's files in {!summary.files}. *)

val files_of : par:Lfm_par.t -> string -> file list
(** Every file of an output folder, read from it, sorted by name: for a caller that holds the folder
    still (the site's {!Lock}, or dev between its compiles). *)

val root_of : Lfm_site.Discover.project -> string
(** The folder a project's lock, state and output belong to. *)

val locked_out : Lock.failure -> summary
(** A lock that could not be taken, as the finding [lfm compile] reports. *)

val lighthouse_line : Lfm_check.Site.page list -> string option
(** [lighthouse  performance 97 · accessibility 100 · best practices 100 · seo 100]: one page's
    scores; for several, each category's lowest and, after [lowest:], the page with the lowest of
    them. [None] without scores. *)

val lighthouse_json : Lfm_check.Site.page list -> Lfm_base.Json.t
(** Every page's scores and metrics, for [--json]. *)

val reasons_line : Lfm_check.Site.page list -> string option
(** [data-reason  3 exemptions: /a/ 2, /b/ 1]: what data-reason exempts, so overuse is visible
    (section 13); [None] when nothing is exempt. *)

val reasons_json : Lfm_check.Site.page list -> Lfm_base.Json.t
(** Each page with exemptions and how many. *)
