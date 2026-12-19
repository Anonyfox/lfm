(** Pages lfm did not build (section 7, [lfm check]): a site's output folder, a single page, or what
    was fetched from a URL, checked with the whole catalogue as a browser reads them (bytes decoded
    and parsed by html5ever, styled by Blitz), then with the site rules and the sitemap. *)

type page = {
  file : string;  (** How findings name it: its path in the folder, or its URL. *)
  served : string;  (** The absolute URL it is served at: its references resolve against it. *)
  bytes : string;
  charset : string option;  (** The transport's charset, when it was fetched. *)
  fetched : Lfm_check.Page.fetched option;  (** How it answered, when it was fetched. *)
}

type site = {
  pages : page list;
  file : string -> string option;  (** What is served at an absolute URL. *)
  shipped : string -> Lfm_check.Page.shipped option;  (** Its size, and a raster's pixels. *)
  made : string -> Lfm_native.Provenance.t;
      (** Where an image says it comes from, by its URL or as a [data:] URL. *)
  styles : Lfm_native.Style.file list;
      (** The stylesheets, fonts and images pages may load, and their scripts and data. *)
  paths : string list;  (** Every URL served, pages included. *)
  answer : string -> Lfm_check.Page.answer option;
      (** How a file lfm fetched answered, by its absolute URL; [None] for a folder's files. *)
  sitemap : string option;
}

type limits = { per_file : int; total : int; references : int }

val limits : limits
(** Section 7's fetch limits, for folders and sitemaps too: 8 MiB a file, 32 MiB of pages, and 512
    files loaded by one page. A site's number of pages is no limit: the bytes bound what a read
    holds. *)

val folder : ?origin:string -> string -> (site, Lfm_base.Diagnostic.t list) result
(** Every [.html] file under a folder, each served at the origin plus its path ([a/index.html] at
    [a/]); without [origin], the site's origin from the home page's canonical URL (or
    [https://lfm.invalid/]). Every other file is served beside them. [Error] when the folder cannot
    be read or exceeds {!limits}. *)

type config = Settings.t
(** What a page's config sets, when its source is known. *)

val read :
  ?par:Lfm_par.t ->
  ?config:(string -> config option) ->
  ?intensity:Lfm_base.Intensity.t ->
  ?select:string ->
  ?props:string list ->
  site ->
  Lfm_base.Diagnostic.t list * Lfm_check.Page.t list * (string * Lfm_native.Style.doc) list
(** The pages as the checks read them, before any rule runs: parsed, styled with
    {!Lfm_check.Styles.names} and then [props] (shorthands expanded), each with what [select]
    matches. The findings are what kept a page from being read ([html.syntax] too); the styles are
    by each page's [file]. *)

val check_scored :
  ?par:Lfm_par.t ->
  ?config:(string -> config option) ->
  ?intensity:Lfm_base.Intensity.t ->
  site ->
  Lfm_base.Diagnostic.t list * Lfm_check.Site.page list
(** {!check}, with each page's Lighthouse scores. *)

val check :
  ?par:Lfm_par.t ->
  ?config:(string -> config option) ->
  ?intensity:Lfm_base.Intensity.t ->
  site ->
  Lfm_base.Diagnostic.t list
(** Parse errors ([html.syntax]), every page rule, the site rules, and the sitemap when there is
    one. [config] gives a page's levels, budgets, offers and copy config by its [file], when the
    site is paired with its source. [intensity] judges every page at that level instead of its
    source's (section 14); without either, intensity is not judged. *)

val previews :
  shipped:(string -> Lfm_check.Page.shipped option) ->
  Lfm_native.Style.file list ->
  (page * Lfm_native.Html5.doc) list ->
  Lfm_native.Style.file list
(** The files as the engine paints from them: each image a page loads at its [src], painted from the
    smallest candidate of its [srcset] (its natural size, then the candidate's bytes). *)

val page_file : ?origin:string -> string -> (site, Lfm_base.Diagnostic.t list) result
(** One page file with only what it loads (its stylesheets, scripts, images and what the stylesheets
    load), read lazily from disk: a page in a large folder costs its own references, not the folder.
    Root-relative links resolve in the page's folder, or in the nearest folder above it (up to eight
    levels) where most of them exist. *)

val size : string -> int
(** A file's size in bytes, [-1] when it cannot be read. *)

val page_bytes :
  ?origin:string ->
  ?name:string ->
  path:string ->
  string ->
  (site, Lfm_base.Diagnostic.t list) result
(** {!page_file} for a page whose bytes are given, as if it were the file at [path] (which need not
    exist): a page on stdin read beside a folder's files. [name] is how findings name it. *)

val references : string -> Lfm_base.Href.t -> string list
(** What a page loads that the checks read (stylesheets, scripts, images, share images, preloads),
    absolute. *)

val css_references : string -> Lfm_base.Href.t -> string list
(** What a stylesheet loads ([url()] and [@import]), absolute. *)
