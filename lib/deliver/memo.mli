(** Each deliverable's last result in this process, by folder: an unchanged deliverable answers at
    once in lfm dev and the agent's hook. What it is made from is one digest: every file in its
    folder, its input and what else the kind names. The download folder's check depends on the site,
    so a remembered result whose folder the site now takes is made again. *)

type 'a t

val create : unit -> 'a t

val find_or_make :
  'a t -> ?also:string -> path:('a -> string option) -> Context.input -> (unit -> 'a) -> 'a
(** The remembered result while nothing it is made from changed, else [make ()], remembered. [also]:
    anything else the result depends on, as bytes. *)
