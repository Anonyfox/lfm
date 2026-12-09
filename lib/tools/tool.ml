(* What a tool answers: its report, and what it made. *)
type payload = Nothing | Text of string | Files of (string * string) list
type t = { report : Lfm_base.Report.t; body : string list; payload : payload }

let make ?(body = []) ?(payload = Nothing) report = { report; body; payload }
let failed command findings ~next = make (Lfm_base.Report.make command ~findings ~next)
