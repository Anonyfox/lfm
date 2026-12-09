(** Pages as their scripts leave them (native/rust/src/script.rs, [settle]): for
    [lfm tools inspect --after], read then as any page is read. *)

val settle :
  ?paths:string list ->
  files:Style.file list ->
  after:int ->
  ('k * Paint.input) list ->
  (('k * (string option, string) Stdlib.result) list, string) Stdlib.result
(** Each page at its screen size, its scripts run through the first load and then [after] virtual
    milliseconds of timers, frames and animations: the document as HTML, its doctype kept; [None]
    for a page without scripts (it stays as served). [files] and [paths] as {!Style.compute} takes
    them. *)
