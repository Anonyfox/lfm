(** Files fetched for [lfm check <url>] (section 7): HTTP/1.1 GET over Eio, TLS 1.2 and 1.3 through
    ocaml-tls with the operating system's root certificates, through the proxy [HTTPS_PROXY] or
    [HTTP_PROXY] names (CONNECT; [NO_PROXY] honoured). Limits: at most 5 redirects, [per_file] bytes
    each (8 MiB), [timeout] seconds a file (15), 8 at a time. The user agent is lfm's own; nothing
    about the person running it is sent. *)

type io = {
  net : [ `Generic ] Eio.Net.ty Eio.Resource.t;
  clock : float Eio.Time.clock_ty Eio.Resource.t;
}
(** The network and the clock of an Eio run. *)

type response = {
  url : string;  (** As asked. *)
  final : string;  (** After redirects; [""] when nothing answered. *)
  status : int;
  content_type : string;
  robots : string list;  (** Its X-Robots-Tag headers. *)
  body : (string, string) result;  (** The bytes, or why there are none. *)
}

val get : io -> ?per_file:int -> ?timeout:float -> string list -> response list
(** Every URL, answered in order; a failure is that file's [Error], never an exception. *)
