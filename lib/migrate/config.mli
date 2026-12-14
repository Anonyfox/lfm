(** A Go lfm page's config in the new format (rewrite/migrate.md 4.2): its [lfm.json] and
    [data/*.json] become one new [lfm.json]; what the new config has no key for ([urls],
    [build.browserData], the built-in [footer]) is handed to the stages that write it into
    templates. Pure: the caller reads the files. *)

type page = {
  config : Lfm_base.Json.t;
      (** The new [lfm.json]: lfm's own keys in the schema's order, then the author's keys (each
          [data.<k>], then each [data/<k>.json] by name) in Go's order. *)
  urls : (string * string) list;
      (** Go's [urls], key to URL in Go's order: each is written where a template read [.urls.<k>].
      *)
  browser_data : string list;
      (** [build.browserData]'s paths as Go wrote them ([data.calc], [urls.anfrage]): each becomes
          part of a [<script type="application/json" id="product-data">] in the template. *)
  footer : Lfm_base.Json.t option;
      (** The built-in footer's settings, [{}] when Go showed it with its defaults (no [footer]
          key); [None] for [footer: false]. *)
  renames : (string * string) list;
      (** Data keys named like one of lfm's own top-level keys ([offers], [title]), each with the
          free name it has in the new config ([offersData]): templates read it there. *)
  offer_details : (string * string) list;
      (** Each offer's fields an lfm offer has no place for, as (offer, field): written under
          [offerDetails.<offer>] beside the offers, and read there by the templates. *)
  findings : Lfm_base.Diagnostic.t list;
      (** [migrate.config], at the Go file and key: values with no place in the new config. *)
}

val page : file:string -> Lfm_base.Json_src.t -> data:(string * Lfm_base.Json_src.t) list -> page
(** [page ~file json ~data]: the Go [lfm.json] read from [file], and each [data/<k>.json] as its
    path and value. Offers take their checkout URL from [urls]; rule levels for a rule lfm renamed
    take its new ID, and levels for a process rule lfm holds fixed ([research.*], [concept.*]) are
    dropped, since lfm refuses them. *)

type site = {
  root : Lfm_base.Json.t;
      (** [lfm-root.json]: [url] is the base URL, then what every page shares. *)
  pages : Lfm_base.Json.t list;  (** Each page's [lfm.json], in the given order: what is its own. *)
}

val site : base_url:string -> Lfm_base.Json.t list -> site
(** Several pages' new configs as a site's (rewrite/migrate.md 4.1): the root takes every value all
    pages share exactly, objects key by key (an offer only whole, as it is one compact value),
    arrays and scalars only when equal everywhere; each page keeps the rest, without its [url].
    Merging the root with a page gives that page's config back, but for [url]. *)
