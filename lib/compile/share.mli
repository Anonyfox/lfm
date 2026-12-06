(** Sharing tags assemble fills in (6.2): [og:image:alt] from [socialImage.alt], and the X tags
    ([twitter:card], [title], [description], [site], [creator]) from what the page already says and
    [social.x]. An authored tag is never replaced; new tags join the page's other sharing tags,
    early in the document where crawlers read. *)

val fill : page:Lfm_tmpl.Value.t -> Lfm_html.Html.node list -> Lfm_html.Html.node list
