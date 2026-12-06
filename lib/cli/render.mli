(** Turns reports, help and the guide into text. The human form groups repeated findings so a large
    site stays readable and cheap in tokens; [--json] carries every finding (section 7, Output). *)

val report : Lfm_tty.Tty.caps -> Lfm_base.Report.t -> string
val help : Lfm_tty.Tty.caps -> Spec.command -> string

val guide : Lfm_tty.Tty.caps -> string
(** Bare [lfm]: what lfm is, the process, every command. Raw Markdown when piped. *)
