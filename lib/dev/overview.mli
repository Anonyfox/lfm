val pages : Lfm_site.Discover.project -> Lfm_site.Discover.page list
(** The pages belonging to this project, in discovery order. *)

val findings :
  ?page:string ->
  Lfm_agent.Sessions.t ->
  Lfm_site.Discover.project ->
  Lfm_agent.Verdict.t option ->
  Lfm_base.Json.t
(** The overlay, restricted to a browser path when given. No verdict yet means no findings. *)

val overview :
  products:Lfm_compile.Build.deliverable list ->
  links:string list * string list * string list ->
  Lfm_agent.Sessions.t ->
  Lfm_site.Discover.project ->
  Lfm_agent.Verdict.t option ->
  compiling:bool ->
  string
(** The dev index with pages, downloads, store files, previews and sessions. [None] before the first
    verdict. *)
