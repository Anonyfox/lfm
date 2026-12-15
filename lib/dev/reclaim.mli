val start :
  sw:Eio.Switch.t ->
  slots:Sockets.t ->
  clock:_ Eio.Time.clock ->
  compiling:bool ref ->
  Frames_view.t ->
  unit ->
  unit
(** Return a signal for the end of a run or the last drawing. Release native memory, then finish
    major cycles when idle. *)
