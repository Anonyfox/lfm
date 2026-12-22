(** lfm agent attach, detach, status and wait (section 8). *)

val attach : unit -> (Harness.t * Harness.result) list
(** Hooks the active harnesses ({!Registry.active}). *)

val detach : unit -> (Harness.t * Harness.result) list
(** Removes lfm's hooks from every harness. A config lfm may not write is a result, never an
    exception. *)

type here =
  | Hooked_before  (** Its hooks were there already. *)
  | Hooked_now  (** Hooked now, and it applies hooks from the next tool call ({!Harness.t.live}). *)
  | Hooked_next_session  (** Hooked now; the harness reads hooks when a session starts. *)
  | Refused of string  (** Its config could not be written (a sandbox), and why. *)

val hook_here : ?opted_out:bool -> unit -> (Harness.t * here) list
(** The harnesses lfm runs inside ({!Harness.t.detect}), hooked when they are not yet; none when
    [LFM_NO_ATTACH=1] opts out ([opted_out]), which leaves hooking to {!attach}. *)

val here_message : Harness.t -> here -> string
(** One line for the agent: what the hooks do in this session, and what to do instead when they
    cannot. *)

val unhooked : unit -> Harness.t list
(** The harnesses lfm runs inside that have no lfm hooks; none when [LFM_NO_ATTACH=1] opts out. *)

type status = { harness : Harness.t; on_machine : bool; hooked : bool; works : bool }

val status : unit -> status list
(** Installation and offline self-test results for every harness. *)

val running : unit -> Rpc.status list
(** The sites whose sockets answered, with their current memory use. *)

val wait : ?timeout:float -> string -> Lfm_base.Json.t option
(** The next verdict event from dev or its fallback journal. [None] on timeout. *)
