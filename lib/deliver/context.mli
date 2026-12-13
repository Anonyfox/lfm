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
}

val get : t -> string list -> Lfm_site.Config.t option
val string : t -> string list -> string option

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
  dir : string;  (** The [deliverables/<kind>] folder, as findings name it. *)
  config : Lfm_site.Config.t option;  (** [deliverables.<kind>] *)
  config_file : string;  (** The lfm.json findings point at while the key is absent. *)
  offers : string list;
  offer : (int * string) option;
  taken : string -> bool;
  lang : string;  (** The page's language. *)
  seller : string option;
  copy : Lfm_check.Page.copy option;
  today : Lfm_research.Day.t;
}
(** What a kind's checks and build read, the same record for every kind. *)

val input : t -> string -> input
(** The page's input for one kind. *)

val v :
  ?config:Lfm_site.Config.t ->
  ?copy:Lfm_check.Page.copy ->
  ?taken:(string -> bool) ->
  ?today:Lfm_research.Day.t ->
  ?path:string ->
  string ->
  t
(** A context for the page in a folder: no config, nothing taken, [today] by default. For tests and
    for [lfm] commands that read one deliverable. *)
