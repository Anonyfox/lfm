(** Content Security Policy (CSP Level 3) as Chrome enforces it on what a page loads and runs:
    policies from a [<meta http-equiv>] or the headers a page was served with, directives with their
    fallbacks, and source lists matched against URLs, nonces and hashes. *)

type policy = {
  directives : (string * string list) list;  (** Names lowercased; the first of a name counts. *)
  report_only : bool;
  from : int;
      (** A meta tag's element: the policy covers only what comes after it; [-1] for a header. *)
}

val parse : ?report_only:bool -> ?from:int -> string -> policy list
(** A header's value (several policies, comma-separated) or a meta tag's content. A meta tag's
    policy ignores [frame-ancestors], [report-uri], [report-to] and [sandbox]. *)

type request =
  | Url of { directive : string; url : Lfm_base.Href.t; nonce : string; integrity : string }
      (** A fetch by the directive it is checked under ([script-src-elem], [img-src], ...), with the
          element's [nonce] and [integrity] attributes ([""] without). Static elements are
          parser-inserted. *)
  | Element of { directive : string; nonce : string; text : string }
      (** An inline [<script>] or [<style>]: [script-src-elem] or [style-src-elem]. *)
  | Attribute of { directive : string; text : string }
      (** A [style] attribute ([style-src-attr]) or an event handler ([script-src-attr]). *)

val allows : self:Lfm_base.Href.t -> policy -> request -> bool
(** The policy lets it through; [self] is the page's URL. A directive the policy lacks, with no
    fallback it has, allows everything. *)

val upgrades : policy list -> bool
(** A policy says [upgrade-insecure-requests]: HTTP requests become HTTPS, so none is mixed. *)

val port_of : Lfm_base.Href.t -> int option
(** The URL's port, its scheme's default when it names none. *)
