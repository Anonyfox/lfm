open Lfm_base
(** One build-identified request per connection to a site. *)

type query = Pre | Hook | Gate | Compile | Wait
type action = Check of query | Status | Stop | Attach | End

type request = {
  build : string;
  action : action;
  lease : string option;
  session : string option;
  call : string;
  files : string list;  (** Absolute targets for Compile, changed files for Hook. *)
  printed : bool;
  starter : bool;
  manifest : bool;  (** Compile: list the published output's files (the deployment manifest). *)
}

type watch_mode = Events | Rescan | Unknown

type status = {
  mode : watch_mode;
  site : string;
  url : string;
  started : float;
  last : float;
  resident : int;
}

type answer = Report of Verdict.t * Json.t | Feedback of string

type response =
  | Answer of string * answer
  | Running of status
  | Log of string * string list
  | Stopped
  | Replace
  | Local
  | Failed of string

val request :
  ?lease:string ->
  ?session:string ->
  ?call:string ->
  ?files:string list ->
  ?printed:bool ->
  ?manifest:bool ->
  action ->
  request
(** A request from this build. A lease identifies an open harness session. *)

val parse : string -> request option
(** The request on a line, or [None] for an invalid message. *)

val mode_name : watch_mode -> string
(** The watch mode in the dev banner and agent status. *)

val info : status -> Json.t
(** The live process details for [agent status]. *)

val encode : response -> string
(** A framed answer for the local socket. *)

val same_user : Unix.file_descr -> bool
(** Whether the kernel identifies the peer as our effective user. *)

val resident : unit -> int
(** This process’s current resident bytes, zero if unavailable. *)

val clear : string -> unit
(** Remove a stale socket under the site lock before starting the watch. *)

val bind : string -> Unix.file_descr
(** Open the site’s private listener. The caller must own the lock. *)

val call : ?timeout:float -> string -> request -> response option
(** Ask an existing server. [None] when absent, unreachable or past the deadline. *)

val attach : string -> show:(string -> string list -> unit) -> bool
(** Follow the terminal log until disconnected. False if no listener answered. *)

val ask :
  ?sent:(unit -> unit) ->
  deadline:float ->
  fallback:(unit -> 'a) ->
  string ->
  request ->
  [ `Answer of answer * string option | `Fallback of 'a | `Timeout | `Unavailable of string ]
(** Ask, starting dev if necessary. [sent] can submit another site’s request before waiting. Only
    the starter receives the preview URL. A terminal running a different build serialises [fallback]
    with its own work. *)
