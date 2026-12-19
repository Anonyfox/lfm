(** Cookies as Chrome's Issues panel judges them (its CookieIssue reasons): a cookie set by another
    site than the page's (third-party), [SameSite=None] without [Secure], an attribute value over
    1024 bytes, a [Domain] that is not ASCII. *)

type t = {
  name : string;
  set_by : string;  (** The URL that set it: a response's, or the page's for [document.cookie]. *)
  third_party : bool;
  problems : string list;  (** The other reasons, as findings say them. *)
}

val judge : page:Lfm_base.Href.t -> set_by:Lfm_base.Href.t -> string -> t
(** A Set-Cookie line (or what a script wrote to [document.cookie]) for a page at [page]. *)

val issue : t -> bool
(** Chrome lists it in the Issues panel. *)
