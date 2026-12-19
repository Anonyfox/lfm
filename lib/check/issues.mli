(** What Chrome's Issues panel and deprecation reports show for a page as it loads, as Lighthouse
    reads them: mixed content, Content Security Policy violations, cookie issues, requests blocked
    by a response's cross-origin policy, and deprecated features. Judged from the page's markup, its
    stylesheets, its script run and, for a fetched page, the headers and cookies it and its files
    were served with. Ads Chrome throttles for heavy resource use are not judged: their frames are
    other sites' and lfm does not run them. *)

val local : Lfm_base.Href.t -> bool
(** Localhost or a loopback address, which browsers count as secure. *)

type finding = int option * string
(** At an element when there is one, and what is wrong. *)

val mixed : Ctx.t -> finding list
(** On an HTTPS page, each subresource or form target over plain HTTP (localhost aside), unless an
    enforced policy upgrades insecure requests. *)

val csp : Ctx.t -> finding list
(** What the page's policies (meta tags, and the headers of a fetched page, report-only ones too)
    block among the files it loads, its inline scripts and styles, style attributes and the
    load-time event handler attributes. *)

val cookies : Ctx.t -> (int option * Cookies.t) list
(** Every cookie the page's responses set (a fetched page's and its files') and its scripts write,
    each once by name and setter, at the script that wrote it. *)

val blocked : Ctx.t -> finding list
(** A fetched page's files a [Cross-Origin-Resource-Policy] refuses, and the cross-origin files and
    frames its [Cross-Origin-Embedder-Policy: require-corp] needs a policy of their own for. *)

val deprecations : Ctx.t -> finding list
(** Each deprecated feature the page uses, in Chrome's words: its markup and stylesheets read, its
    scripts as they ran. *)
