(** The watch and request loop for one site. *)
val run :
  share:Share.t ->
  par:Lfm_par.t ->
  root:string ->
  sessions:Lfm_agent.Sessions.t ->
  control:Control.t ->
  sw:Eio.Switch.t ->
  clock:_ Eio.Time.clock ->
  slots:Sockets.t ->
  socket:Unix.file_descr ->
  skip:string list ->
  compiling:bool ref ->
  browsers:string list Atomic.t ->
  install:
    (first:bool ->
    writes:Lfm_agent.Windows.change list ->
    products:Lfm_compile.Build.deliverable list ->
    Lfm_site.Discover.project option ->
    Lfm_agent.Verdict.t ->
    Lfm_compile.Build.preview option ->
    unit) ->
  Lfm_native.Watch.t option ->
  int
(** Run under the site lock until stopped and return the exit code. [install] receives the in-memory
    build, [None] if discovery failed. *)
