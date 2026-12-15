(** A coding harness's adapter and the kit adapters are built from (section 8, after fennec's
    fastlane). An adapter owns only what differs between harnesses: where its hook config lives, the
    events and tool matcher, extra steps, and the JSON its feedback is wrapped in. Installing writes
    one entry per event, marked ["lfm-agent"], into the user's global config and keeps everything
    else; detaching removes exactly those. *)

type result = { harness : string; path : string; changed : bool; message : string }

type t = {
  id : string;
  name : string;  (** As people call it. *)
  detect : unit -> bool;  (** We run inside it (its environment says so). *)
  installed : unit -> bool;  (** It is on this machine (its config folder exists). *)
  live : bool;
      (** Hooks attached during a session apply from its next tool call. Where false (Codex reads
          them once, at the start), they apply from the next session. *)
  install : unit -> result;
  uninstall : unit -> result;
  status : unit -> bool;  (** Our hook is in its config now. *)
  render_feedback : text:string -> string;  (** After a tool: the text, in its injection shape. *)
  render_block : (reason:string -> string) option;
      (** At the end of a turn: a block, for harnesses with a stop event. *)
}

(** {1 The kit} *)

val home : unit -> string
(** The adapter home, or the working folder when HOME is unset. *)

val with_home : string -> (unit -> 'a) -> 'a
(** [with_home dir f]: [f] with every adapter reading and writing under [dir] instead of the user's
    home; the process environment is never changed. *)

val in_home : string -> string
(** Resolve a harness config path against the current home. *)

val read_file : string -> string option
(** The contents of a config, or [None] when unavailable. *)

val write_file : string -> string -> unit
(** Replace a config atomically, following a link to the user's dotfiles. *)

val json_string : string -> string
(** Quote a string for a JSON hook or trust entry. *)

val contains : string -> string -> bool
(** Whether the first string contains the second. *)

val marker : string
(** The marker identifying entries installed by lfm. *)

val command : ?pre:bool -> ?stop:bool -> harness_id:string -> unit -> string
(** The command a harness runs: this lfm binary, [agent hook --harness <id>] ([--pre] before a tool
    or [--stop] at the end of a turn), with the marker. *)

val status_message : string
(** What the harness displays while lfm checks the site. *)

val timeout : int
(** Seconds a harness gives the hook; the hook's own waits stay inside it. *)

(** A JSON hooks file: nested (Claude Code, Codex, Gemini; the hook's timeout in the harness's unit,
    seconds or milliseconds) or flat (Cursor). *)
type shape = Nested of { timeout : int } | Flat

val install_script : harness_id:string -> path:string -> command:string -> result
(** Install the event script, preserving a script without our marker. *)

val uninstall_script : harness_id:string -> path:string -> result
(** Remove the script only when it has our marker. *)

val result : string -> string -> bool -> string -> result
(** The adapter, config path, change flag and explanation of an install or removal. *)

(** {1 Adapters} *)

type event = { on : string; matcher : string option; stop : bool }
(** A harness event lfm hooks: its name, the tools it matches, whether it ends a turn. *)

val after : ?matcher:string -> string -> event
(** An event after a tool. *)

val at_stop : string -> event
(** The event at the end of a turn. *)

val adapter :
  ?dirs:string list ->
  ?render_block:(reason:string -> string) ->
  id:string ->
  name:string ->
  env:string list ->
  config:string ->
  live:bool ->
  install:(harness_id:string -> path:string -> result) ->
  uninstall:(harness_id:string -> path:string -> result) ->
  render_feedback:(text:string -> string) ->
  unit ->
  t
(** An adapter from what differs: the environment variables that say it runs, its config file
    relative to the home folder (the harness is on the machine when one of [dirs] is, by default the
    config's top folder; hooked while the config holds our marker), and how hooks go in and out of
    the config. *)

val json_adapter :
  ?trust:((event * string) list -> unit) ->
  ?untrust:((event * string) list -> unit) ->
  ?render_block:(reason:string -> string) ->
  shape:shape ->
  id:string ->
  name:string ->
  env:string list ->
  config:string ->
  live:bool ->
  events:event list ->
  render_feedback:(text:string -> string) ->
  unit ->
  t
(** An adapter whose config is a JSON hooks file: one entry per event, each running this lfm's hook
    for [id]. [trust] runs after installing and [untrust] before removing, with each event and its
    command (Codex's trust hashes). *)

(** {1 Feedback shapes} *)

val render_camel : event:string -> text:string -> string
(** Additional context for a Claude, Codex or Gemini tool event, empty for silence. *)

val render_cline : text:string -> string
(** Cline's context modification, an empty object for silence. *)

val render_cursor : text:string -> string
(** Cursor's additional context, empty for silence. *)

val render_stop_block : reason:string -> string
(** Claude and Codex's decision to continue the turn with the given reason. *)

val render_cursor_block : reason:string -> string
(** The follow-up message Cursor sends to continue a turn. *)
