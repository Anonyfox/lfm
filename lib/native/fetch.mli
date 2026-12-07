(** Files fetched over HTTP(S) for [lfm check <url>] (section 7), through Go's net/http in the one
    Go archive: at most 5 redirects, [per_file] bytes each (8 MiB), a timeout per file (15 s), 8 at
    a time. The user agent is lfm's own; nothing about the person running it is sent. *)

type file = {
  url : string;  (** As asked. *)
  final : string;  (** After redirects. *)
  status : int;
  content_type : string;
  robots : string list;  (** Its X-Robots-Tag headers. *)
  body : (string, string) result;  (** The bytes, or why there are none. *)
}

val get : ?per_file:int -> ?timeout_ms:int -> string list -> (file list, string) result
(** Every URL in one call, answered in order. *)
