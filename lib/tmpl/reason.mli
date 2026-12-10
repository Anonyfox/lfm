(** What is wrong with a template's values (5.2): each reason found before rendering by {!Check} or
    while rendering by {!Render}, with one rule, one wording and one fix. Kinds are named as
    {!Value.describe} names them: ["a string"], ["a list"]. *)

type t =
  | Unbound of { name : string; asset : bool }
      (** A name nothing binds; [asset]: in a component's CSS or JS, which see only [site]. *)
  | Not_set of { path : string option; parent : string option; field : string; keys : string list }
      (** A map without the field: the path read, the path of the map, the keys it has. *)
  | Null_field of { parent : string option; field : string }  (** A field of a null. *)
  | Not_a_map of { parent : string option; kind : string; field : string }
      (** A field of something that is not a map. *)
  | Index_list of string  (** A list indexed with this kind. *)
  | Index_map of string  (** A map indexed with this kind. *)
  | Not_indexable of string
  | Cannot_slice of string
  | Cannot_negate of string
  | Concat_types of string * string  (** [~] on these kinds. *)
  | Plus_strings  (** [+] on two strings. *)
  | Arithmetic of string * string
  | Filter_needs of { filter : string; what : string; kind : string }
      (** The filter's input is of the wrong kind: [what] it needs. *)
  | Filter_string of { filter : string; kind : string }
      (** An argument the filter reads as text is not a string. *)
  | Join_unprintable of string
  | Item_without of string  (** An item of the list lacks the field a filter reads. *)
  | No_component of string
  | Needs_call_block of string  (** A component with a slot, called without [{% call %}]. *)
  | No_slot of string  (** A component without a slot, called with [{% call %}]. *)
  | Unprintable of { kind : string; fields : string list }
      (** Printing this kind into HTML text; a map's fields, which print, when known. *)
  | Unprintable_in of { kind : string; where : string; fields : string list }
      (** Printing this kind into an attribute or CSS: [where] says which. *)
  | Markup_in_script  (** A component's HTML printed into a script. *)
  | Map_loop  (** A for loop over a map. *)
  | Loop_needs_list of string

val describe : t -> Lfm_base.Rule.t * string * string
(** The rule, what is wrong, and the fix. *)
