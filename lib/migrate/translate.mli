(** Go lfm templates to lfm's Jinja subset (rewrite/migrate.md 4.3, 4.4): the dot resolved
    statically, partials and defines to components (or inlined where the plan says), [style] and
    [script] helpers to imports, [data] and [urls] folded as the config moves them. Every template
    printed here is checked by lfm's own template parser. *)

type finding = { file : string; line : int; message : string; fix : string }
(** A construct with no translation ([migrate.template]), where it is. *)

type component = {
  name : string;  (** Its call name: snake_case. *)
  html : string;  (** Its template. *)
  css : string list;  (** Stylesheets its Go helpers named, in order, as written. *)
  js : string list;
  from : string;  (** The Go template it came from: its partial path or the file of its define. *)
}

type output = {
  html : string;  (** The page's template. *)
  css : string list;  (** Stylesheets the page's own helpers named, in order, as written. *)
  js : string list;
  components : component list;  (** Every component the page calls, its own and those it calls. *)
  findings : finding list;
  sorted : string list list;
      (** Maps in the page's config, by path, that a range walks: Go walked them by sorted key, lfm
          walks them in their order, so the config writes them sorted. *)
  lacking : string list;
      (** Components this page calls without a value its data lacks (Go's partial read it as empty):
          written into the page, where the page's data says what to guard. *)
}

type page = {
  file : string;  (** The Go template's path, for findings. *)
  source : string;
  partial : string -> (string * string) option;
      (** A Go template name ([partials/x.html.tmpl]) to its file and source. *)
  templates : (string * string) list;
      (** Every other Go template of the project, file and source: Go lfm loads all of them, so a
          [define] in any is callable. *)
  data : Lfm_base.Json.t;
      (** The page's values as its new config has them, or a printable's [data/*.json] by file name:
          shapes for [range]. *)
  urls : (string * string) list;  (** Each [urls] key and what to write instead. *)
  browser_data : string list;  (** [build.browserData]'s paths, as Go wrote them. *)
  renames : (string * string) list;
      (** Page values the new config holds under another name ({!Config.page}'s renames). *)
  offer_details : (string * string) list;
      (** Offers' fields read from [offerDetails] now, as (offer, field) ({!Config.page}). *)
  printable : bool;  (** A printable's template: Go lfm's generators and arithmetic. *)
  variants : (string * string list) list;
      (** A printable's axes and their values, for [.Edition.Is]; [[]] for a page. *)
}

val calls : string -> string list
(** The Go template names a template calls with [{{template}}], each once: what the plan counts. *)

val page : inline:(string -> bool) -> page -> output
(** The page's template and components; [inline] says which component (by call name) is written in
    place instead. *)

val external_key : string
(** The new config's key for Go's external [urls]: templates print them as
    [page.externalLinks.<key>]. *)

val is_external : string -> bool
(** An absolute http(s) URL, after a site's own URLs became paths. *)

val component_name : string -> string
(** A Go template name as a component's call name: [partials/site/footer.html.tmpl] → [site_footer].
*)
