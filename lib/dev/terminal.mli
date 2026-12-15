val line :
  browsers:string list ->
  root:string ->
  writes:Lfm_agent.Windows.change list ->
  Preview.change ->
  Lfm_agent.Verdict.t ->
  string
(** A save with its authors, affected pages, browser count and time. *)

val header : products:int -> string -> Lfm_agent.Verdict.t -> string
(** The first line, with the preview address and the size of the site. *)

val pinned :
  ?sessions:Lfm_agent.Sessions.t ->
  url:string ->
  Lfm_tty.Tty.caps ->
  string ->
  Lfm_agent.Verdict.t ->
  string list
(** Open problems below the event log, naming their authors when sessions are available. *)
