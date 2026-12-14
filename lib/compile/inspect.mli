(** [lfm check] (section 7): any built page or site, however it was made. A folder, an [.html] file
    or a URL is read within the limits, checked with the whole catalogue as browsers read it, and,
    when it is the output of an lfm site or page (found beside it, or named with [--source]),
    checked with that source's config and compared with what the source compiles to now. *)

type summary = {
  target : string;
  pages : int;  (** Pages checked. *)
  source : string option;  (** The source the target was paired with. *)
  findings : Lfm_base.Diagnostic.t list;
  skipped : (string * string) list;  (** Rules that did not run, and why. *)
  lighthouse : (string * Lfm_check.Lighthouse.scores) list;  (** Each page's Lighthouse scores. *)
}

val url_site :
  ?origin:string -> ?bytes:string -> string -> (Foreign.site, Lfm_base.Diagnostic.t list) result
(** A page at a URL with what it loads (stylesheets, scripts, fonts, images, within section 7's
    limits), read as a browser reads it. [bytes]: the page itself is given, served at the URL, and
    only what it loads is fetched. *)

val with_io : (Lfm_net.Http.io -> 'a) -> 'a
(** The network, in an Eio run of its own. *)

val text_target : string -> bool
(** A [.txt] or [.md] file name. *)

val run :
  ?par:Lfm_par.t ->
  ?origin:string ->
  ?source:string ->
  ?lang:string ->
  ?intensity:Lfm_base.Intensity.t ->
  string ->
  summary
(** A [.txt] or [.md] file is read as prose and checked with the copy rules
    ({!Lfm_check.Text_check}), in the language [lang] when given. *)
