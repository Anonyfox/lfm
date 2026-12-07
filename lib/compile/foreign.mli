(** Pages lfm did not build (section 7, [lfm check]): a site's output folder, a single page, or what
    was fetched from a URL, checked with the whole catalogue as a browser reads them (bytes decoded
    and parsed by html5ever, styled by Blitz), then with the site rules and the sitemap. *)

type page = {
  file : string;  (** How findings name it: its path in the folder, or its URL. *)
  served : string;  (** The absolute URL it is served at: its references resolve against it. *)
  bytes : string;
  charset : string option;  (** The transport's charset, when it was fetched. *)
  robots_header : string list;
}

type site = {
  pages : page list;
  file : string -> string option;  (** What is served at an absolute URL. *)
  shipped : string -> Lfm_check.Page.shipped option;  (** Its size, and a raster's pixels. *)
  styles : Lfm_native.Style.file list;  (** The stylesheets and fonts pages may load. *)
  sitemap : string option;
}

type limits = { per_file : int; total : int; files : int }

val limits : limits
(** Section 7's fetch limits, for folders too: 8 MiB a file, 32 MiB of pages, 512 pages. *)

val folder : ?origin:string -> string -> (site, Lfm_base.Diagnostic.t list) result
(** Every [.html] file under a folder, each served at the origin plus its path ([a/index.html] at
    [a/]); without [origin], the site's origin from the home page's canonical URL (or
    [https://lfm.invalid/]). Every other file is served beside them. [Error] when the folder cannot
    be read or exceeds {!limits}. *)

type config = {
  level : Lfm_base.Rule_id.t -> Lfm_check.Page.level option;
  budget : string -> int option;
  offers : Lfm_check.Page.offer list;
  copy : Lfm_check.Page.copy;
}

val check :
  ?par:Lfm_par.t -> ?config:(string -> config option) -> site -> Lfm_base.Diagnostic.t list
(** Parse errors ([html.syntax]), every page rule, the site rules, and the sitemap when there is
    one. [config] gives a page's levels, budgets, offers and copy config by its [file], when the
    site is paired with its source. *)

val only : string -> site -> site
(** The site with one page: a single [.html] file checked beside its folder's files. *)
