val start :
  sw:Eio.Switch.t ->
  slots:Sockets.t ->
  clock:_ Eio.Time.clock ->
  compiling:bool ref ->
  par:Lfm_par.t ->
  Frames_view.t ->
  unit ->
  unit
(** Return a signal for the end of a run or the last drawing. Release native memory; when idle, end
    the worker domains too and finish major cycles on the one left. *)
