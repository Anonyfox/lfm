(** The keys of [deliverables.<kind>] every kind reads alike, read and checked once: [language],
    [sell], [path], [offer], and the seller; and the two shapes several kinds share, papers per
    language and the Google masters buyers copy. A kind reads its own keys with {!value} and
    {!string}, and reports them at {!at}. *)

type sell = Page | Shops | Bundle | Free

type t = {
  lang : string;  (** [deliverables.<kind>.language], else the page's. *)
  sell : sell;  (** [page] (the default), [shops], [bundle] or [free]. *)
  path : string option;
      (** The download folder, valid and not the site's already: unguessable when it sells on its
          page, readable when it is free. *)
}

val read :
  kind:string ->
  config:Lfm_base.Rule.t ->
  ?sells:sell list ->
  ?default:sell ->
  ?seller:bool ->
  Context.input ->
  t * Lfm_base.Diagnostic.t list
(** The settings and what is wrong with them: no [deliverables.<kind>] at all, a [sell] the kind
    does not have ([sells], all four by default; [default] when unset, [Page] by default), an
    [offer] that names no offer or prices a free one ([config]), a missing, guessable, unreadable or
    taken path ([deliver.path]), and, with [seller] (the default), no [seller.name]
    ([deliver.seller]). *)

val value : Context.input -> string -> Lfm_site.Config.t option
(** [deliverables.<kind>.<key>] *)

val string : Context.input -> string -> string option

val at : Context.input -> string -> Lfm_base.Diagnostic.location
(** Where a finding about [deliverables.<kind>.<key>] points: the key, else the kind's settings,
    else lfm.json. *)

val papers :
  kind:string ->
  config:Lfm_base.Rule.t ->
  Context.input ->
  (string * string list) list * Lfm_base.Diagnostic.t list
(** [papers]: per language, the papers it prints on ([a4], [letter]); others are [config] errors. *)

val masters :
  kind:string ->
  key:string ->
  app:Google.app ->
  rule:Lfm_base.Rule.t ->
  Context.input ->
  (string * string) list * Lfm_base.Diagnostic.t list
(** [<key>]: per edition, the link to its shared Google master; a link that is not one of [app]'s
    documents is a [rule] finding. *)

val sell_name : sell -> string
