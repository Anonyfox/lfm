(* What a tool answers: its report, and what it made. *)
type payload = Nothing | Text of string | Files of (string * string) list
type t = { report : Lfm_base.Report.t; body : string list; payload : payload; pipes : bool }

let make ?(body = []) ?(payload = Nothing) ?(pipes = false) report =
  { report; body; payload; pipes }

let failed ?pipes command findings ~next =
  make ?pipes (Lfm_base.Report.make command ~findings ~next)
