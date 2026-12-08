(** The dev server's HTTP (section 9), as pure functions: GET and HEAD for this machine's host names
    only, files from the output with clean URLs, the reload client injected into HTML. *)

type request = { meth : string; target : string; host : string option }
type response = { status : int; headers : (string * string) list; body : string }

val parse_head : string list -> request option
(** The request line and the header lines. *)

val local_host : port:int -> string -> bool
(** A Host header naming this machine (127.0.0.1, localhost, [::1]) at the server's port: anything
    else is refused, against DNS rebinding. *)

val reason : int -> string
val mime : string -> string

val path_of : string -> string
(** The decoded path of a request target, without query or fragment. *)

type found = File of string | Redirect of string | Missing

val resolve : output:string -> string -> found
(** The file a path serves: a folder's index.html, a folder without its slash redirected; nothing
    outside the output and nothing hidden. *)

val inject : string -> string -> string
(** The snippet before [</body>], else at the end. *)

val respond : ?headers:(string * string) list -> int -> string -> response
val text : int -> string -> response

val query : string -> (string * string) list
(** A request target's query parameters, decoded as a form. *)

val encode : string -> string
(** A value as a query parameter: every byte but the unreserved ones (and [/]) percent-encoded. *)
