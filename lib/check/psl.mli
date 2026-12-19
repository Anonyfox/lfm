(** Which hosts are one site, as browsers decide what is third-party: a host's registrable domain by
    the Public Suffix List (publicsuffix.org, MPL-2.0; data/), the list read on first use. *)

val registrable : string -> string
(** The registrable domain of a host name (lowercased): its public suffix and one label more
    ([shop.example.co.uk] is [example.co.uk]). A host that is itself a public suffix, or has one
    label, is its own. *)

val site : Lfm_base.Href.t -> string option
(** The URL's schemeful site: its scheme and registrable domain ([https://example.co.uk]); an IP
    address stands for itself. [None] for a URL without a host. *)

val same_site : Lfm_base.Href.t -> Lfm_base.Href.t -> bool
(** Both URLs are of one schemeful site. *)
