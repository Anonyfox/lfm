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
  pages_seen : Lfm_check.Site.page list;  (** What the report says of each page. *)
  files : string list;
      (** Each page checked, as its findings name it, and each page a sitemap lists that did not
          answer. *)
}

type verdict = { file : string; errors : int; warnings : int }

val verdicts : summary -> verdict list
(** Each page's errors and warnings, by file name. *)

val url_site :
  ?origin:string ->
  ?bytes:string ->
  string ->
  (Foreign.site * Lfm_base.Diagnostic.t list, Lfm_base.Diagnostic.t list) result
(** A page at a URL with what it loads (stylesheets, scripts, fonts, images, within section 7's
    limits), read as a browser reads it. A URL that answers with a sitemap (or a sitemap index) is
    every page it lists, read as one site, with a finding for each listed page that did not answer.
    [bytes]: the page itself is given, served at the URL, and only what it loads is fetched. *)

val sitemap_locs : string -> string list
(** Every [<loc>] of a sitemap or a sitemap index, in order. *)

val is_sitemap : string -> bool
(** A sitemap or a sitemap index, not an HTML page. *)

val sitemap_site :
  ?origin:string ->
  string ->
  string ->
  (Foreign.site * Lfm_base.Diagnostic.t list, Lfm_base.Diagnostic.t list) result
(** [sitemap_site name xml]: the pages a sitemap (or an index's sitemaps) lists, as {!url_site}
    reads them; refused past the 32 MiB lfm check reads. *)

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
