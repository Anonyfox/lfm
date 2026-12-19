(** Files fetched for [lfm check <url>], the tools' URL inputs and [lfm paper cite] (section 7):
    HTTP/1.1 GET in the Rust engine (native/rust/src/fetch.rs), TLS 1.2 and 1.3 through rustls with
    the operating system's root certificates, through the proxy [HTTPS_PROXY] or [HTTP_PROXY] names
    (CONNECT; [NO_PROXY] honoured). Limits: at most 5 redirects, [per_file] bytes each (8 MiB),
    [timeout] seconds a file (15), 8 at a time. The user agent is lfm's own; nothing about the
    person running it is sent. *)

type response = {
  url : string;  (** As asked. *)
  final : string;  (** After redirects; [""] when nothing answered. *)
  status : int;
  content_type : string;
  headers : (string * string) list;  (** The final answer's headers, names lowercased, in order. *)
  cookies : (string * string) list;
      (** Every Set-Cookie line on the way, redirects included, each with the URL that set it. *)
  body : (string, string) result;  (** The bytes, or why there are none. *)
}

val header : response -> string -> string list
(** The values of a header (its name lowercased), in order. *)

val get : roots:(unit -> string) -> ?per_file:int -> ?timeout:float -> string list -> response list
(** Every URL, answered in order; a failure is that file's [Error], never an exception. [roots]: the
    trusted root certificates as PEM, asked for only when a URL is fetched over the web. *)
