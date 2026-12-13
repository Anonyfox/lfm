(** What a page gives every deliverable it sells, read from its merged config once: the folder, the
    keys every kind reads the same way, and where its files go. Each kind's [Deliverable] reads its
    own [deliverables.<kind>] settings from here; nothing else in compile knows them. *)

type t = {
  dir : string;  (** The page's folder. *)
  path : string;  (** The page's path in the site: ["/"] for a standalone page. *)
  config : Lfm_site.Config.t option;  (** The page's merged config. *)
  config_file : string;
      (** The page's lfm.json: where findings about [deliverables.<kind>] point while the key is
          absent. *)
  taken : string -> bool;
      (** A first path segment the site already uses (a page, a group, a name lfm keeps): no
          download folder may take it. *)
  copy : Lfm_check.Page.copy option;  (** The project's copy policy, for listings and guides. *)
  today : Lfm_research.Day.t;
  base : Lfm_site.Url.base option;  (** The site's [url]. *)
  served : string;  (** The page's address in the site, as links write it. *)
}

val get : t -> string list -> Lfm_site.Config.t option
val string : t -> string list -> string option

val title : t -> string option
(** The page's [title]. *)

val public_url : t -> string -> string option
(** A free folder's absolute address, when the site has a [url]. *)

val public_path : t -> string -> string
(** A free folder's address as the site's links write it: [/<path>/] under the site's path. *)

val lang : t -> string
(** [language], ["en"] without it. *)

val seller : t -> string option
(** [seller.name] *)

val offers : t -> string list
(** The names in [offers]. *)

val levels : t -> Lfm_base.Rule_id.t -> Lfm_check.Page.level option
(** The page's [rules], as every finding of its deliverables is leveled. *)

val settings : t -> string -> Lfm_site.Config.t option
(** [deliverables.<kind>] *)

val offer : t -> string -> (int * string) option
(** The price of the offer [deliverables.<kind>.offer] names, from the page's [offers]: minor units
    and currency. *)

val kinds : string list
(** Every kind a page sells, in the order lfm lists them: book, paper, printable, spreadsheet,
    document, deck, bundle. *)

val kind_of : string -> string option
(** A product's kind by its id: [printable], or [printable-<name>] for another one on the page. *)

val ids : t -> (string * string) list
(** The page's products, id and kind, in {!kinds} order: each [deliverables/<id>] folder, and each
    bundle its config names. The functions below take an id where they say kind. *)

val pictured : t -> string -> bool
(** Its listing images are shown: it sells in shops, or the page's bundle that holds it does. *)

val in_shops : t -> string -> bool
(** [deliverables.<kind>.sell] is ["shops"]. *)

val folder : t -> string -> string
(** [deliverables/<kind>] in the page's folder. *)

val exists : t -> string -> bool
(** The page has that folder. *)

val distribution : t -> string -> string
(** The folder the kind's package goes to inside the distribution: [<kind>], or [<page>/<kind>] in a
    site. *)

type input = {
  id : string;
      (** Its key in [deliverables] and its folder's name: [printable], [printable-sample]. *)
  dir : string;  (** The [deliverables/<id>] folder, as findings name it. *)
  page : string;  (** The page's path in the site. *)
  config : Lfm_site.Config.t option;  (** [deliverables.<kind>] *)
  config_file : string;  (** The lfm.json findings point at while the key is absent. *)
  offers : string list;
  offer : (int * string) option;
  taken : string -> bool;
  lang : string;  (** The page's language. *)
  seller : string option;
  copy : Lfm_check.Page.copy option;
  today : Lfm_research.Day.t;
  pictured : bool;  (** {!pictured}: paint its listing images. *)
}
(** What a kind's checks and build read, the same record for every kind. *)

val input : t -> string -> input
(** The page's input for one kind. *)

val v :
  ?config:Lfm_site.Config.t ->
  ?copy:Lfm_check.Page.copy ->
  ?taken:(string -> bool) ->
  ?today:Lfm_research.Day.t ->
  ?base:Lfm_site.Url.base ->
  ?path:string ->
  string ->
  t
(** A context for the page in a folder: no config, nothing taken, [today] by default. For tests and
    for [lfm] commands that read one deliverable. *)
