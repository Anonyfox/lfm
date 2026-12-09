(** Turns reports, help and the guide into text. The human form groups repeated findings so a large
    site stays readable and cheap in tokens; [--json] carries every finding (section 7, Output). *)

val printable : string -> string
(** Control characters other than the line break replaced by "?": text from outside lfm, safe for a
    terminal. *)

val relative : string -> string
(** A path relative to the working folder when it lies inside it, as written (the human report makes
    it {!printable}; JSON carries it exactly). *)

val report : ?body:(Lfm_tty.Tty.caps -> string) -> Lfm_tty.Tty.caps -> Lfm_base.Report.t -> string
(** [body] prints the report's [data] for people, between the headline and the findings. *)

val help : ?action:Spec.action -> Lfm_tty.Tty.caps -> Spec.command -> string
(** [lfm <command> --help]: the usage line, the summary, then every action, argument and flag. With
    [action] (lfm tools score --help): that action's usage, help, arguments, flags and examples. *)

val guide : Lfm_tty.Tty.caps -> string
(** Bare [lfm]: what lfm is, the process, every command. Raw Markdown when piped. *)
