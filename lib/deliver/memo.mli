(** Standalone builds use the same recorded reads as a compile. Within a compile the product stage
    owns the answer. A taken download path invalidates the remembered result. *)

type 'a t

val create : unit -> 'a t
(** An empty memory for one kind of deliverable. *)

val find_or_make :
  'a t -> ?also:string -> path:('a -> string option) -> Context.input -> (unit -> 'a) -> 'a
(** The remembered result while nothing it is made from changed, else [make ()], remembered. [also]:
    anything else the result depends on, as bytes. *)
