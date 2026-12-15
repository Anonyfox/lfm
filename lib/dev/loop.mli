(** The watch and request loop for one site. *)
val run :
  par:Lfm_par.t ->
  root:string ->
  url:string ->
  control:Control.t ->
  sw:Eio.Switch.t ->
  clock:_ Eio.Time.clock ->
  slots:Sockets.t ->
  socket:Unix.file_descr ->
  skip:string list ->
  compiling:bool ref ->
  output:string ->
  published:(Lfm_compile.Output.t list -> 'a) ->
  existing:(string -> 'a) ->
  install:
    (first:bool ->
    paths:string list ->
    Lfm_site.Discover.project option ->
    Lfm_agent.Verdict.t ->
    'a option ->
    unit) ->
  Lfm_native.Watch.t ->
  int
(** Run under the site lock until stopped and return the exit code. [install] receives the existing
    or published preview, [None] when this verdict left it alone. *)
