(** The sharing family: what preview crawlers read beyond Open Graph's four fields (seo.social owns
    those): platform tags, share image sizes, X player cards, Discord component embeds, Farcaster
    mini-app embeds and Snapchat stickers. Shipped media is read from its bytes; remote media is
    reported as not inspected, never fetched. *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list
