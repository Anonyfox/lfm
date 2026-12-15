type t
(** The newest paint inputs and the last clean version of each served page. *)

type change = { reload : string list; css : string list }

val create : unit -> t
(** An empty preview before the first compile. *)

val url : string -> string
(** The browser's directory URL for a discovered page. *)

val update :
  t ->
  first:bool ->
  output:string ->
  pages:string list ->
  broken:string list ->
  Lfm_compile.Build.preview ->
  change * Lfm_compile.Build.frame list
(** Install clean pages independently. Return browser changes and the newest pages to paint, errors
    included. The first run establishes the baseline and queues no drawings. Use [output] only for
    an earlier good version on the first failure. *)

val answer : t -> string -> Http.response
(** Serve a decoded absolute path, redirecting a missing home page to the overview. *)

val resources : t -> Lfm_native.Style.file list -> string -> Lfm_native.Style.file list
(** Index paint inputs once per asset change. Select the newest page's resources, even on errors. *)
