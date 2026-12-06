(** What checks ask of URLs a page contains. *)

val public : string -> bool
(** An absolute http(s) URL a visitor anywhere can reach: a host that is not local ([localhost],
    [.local], [.test], [.invalid]), not a private, loopback or link-local address, no credentials,
    no fragment. It does not ask DNS. *)
