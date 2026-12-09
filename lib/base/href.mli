(** URLs as browsers read them: the WHATWG URL Standard's basic parser, for every URL a page
    contains (links, canonical and share URLs, checkout links, structured data). Relative URLs
    resolve against a base; the result serialises as a browser's [href] does.

    Hosts: ASCII domains are lowercased and checked for forbidden code points, IPv4 in all its
    legacy forms and IPv6 are parsed and serialised canonically. A domain with non-ASCII letters is
    kept as written, lowercased, and marked {!unicode_host}: browsers would map it through IDNA,
    which lfm does not, so checks that compare hosts treat it as unknown. *)

type host =
  | Domain of string  (** Lowercase ASCII, or Unicode (see {!unicode_host}). *)
  | Ipv4 of string  (** Dotted decimal. *)
  | Ipv6 of string  (** Compressed, lowercase, without brackets. *)
  | Opaque of string  (** The host of a URL whose scheme is not special, percent-encoded. *)
  | Empty  (** [file:///] and non-special URLs such as [foo:///x]. *)

type t = private {
  scheme : string;  (** Lowercase, without the colon. *)
  username : string;  (** Percent-encoded. *)
  password : string;
  host : host option;  (** [None] for URLs without an authority: [mailto:], [data:]. *)
  port : int option;  (** [None] when absent or the scheme's default. *)
  path : string;
      (** As serialised: segments joined with [/] after a leading [/], or the opaque path of
          [mailto:a@b.c] ([a@b.c]). *)
  opaque : bool;  (** The path is opaque: the URL cannot be a base. *)
  query : string option;  (** Without [?]. *)
  fragment : string option;  (** Without [#]. *)
}

val parse : ?base:t -> string -> (t, string) result
(** The URL, resolved against [base] when relative; [Error] says why browsers would refuse it (no
    scheme and no base, a bad host or port, an opaque base). Tabs and newlines inside are removed
    and surrounding spaces trimmed, as browsers do. *)

val href : t -> string
(** The serialised URL. *)

val special : t -> bool
(** http, https, ws, wss, ftp or file. *)

val host_string : t -> string
(** The host as serialised ([[::1]] for IPv6), or [""]. *)

val unicode_host : t -> bool
val without_fragment : t -> t

val default_port : string -> int option
(** The default port of a special scheme. *)

val percent_decode : string -> string
(** [%xx] escapes decoded to the bytes they stand for; a malformed escape stays as written (a path
    "my%20photo.jpg" names the file "my photo.jpg", "100%.png" itself). *)

val percent_encode_segment : string -> string
(** One path segment as a URL holds it: every byte other than letters, digits, [-._~] and the
    segment's own delimiters ([!$&'()*+,;=:@]) as a [%XX] escape, so a file name with a space, a
    ["#"] or a ["?"] stays one segment. *)

val form_decode : string -> string option
(** Form data ([application/x-www-form-urlencoded]): ["+"] is a space; a malformed escape is [None].
*)
