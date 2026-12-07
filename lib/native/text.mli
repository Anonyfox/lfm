(** The copy rules' text engines (section 13), in the Go archive for exact parity with Go lfm: RE2
    regular expressions, as the rules and the authors' [copyBans] are written, and the AI-text
    estimate, whose models were fitted on Go's own measurements. *)

val scan :
  string list -> string list -> (((int * int) list array, string) result array, string) result
(** [scan patterns texts]: for each pattern (Go syntax, flags inline such as [(?i)]), either why it
    does not compile, or every match in each text as byte offsets, in order. One call for all. *)

type signal = { feature : string; detail : string; weight : float }
type passage = { attributed : bool; paragraph : int; contribution : float; signals : signal list }

type estimate = {
  words : int;
  score : float;  (** 0 to 1. *)
  likely : bool;  (** Over the language's threshold: about 1 % false alarms on human writing. *)
  signals : signal list;  (** The habits that moved it, strongest first. *)
  strongest : int;  (** The first paragraph of the window that reads most generated. *)
  passages : passage list;  (** When likely: the paragraphs whose removal lowers it most. *)
}

val estimate : ?passages:int -> (string list * string) list -> (estimate list, string) result
(** Each text, as paragraphs with its language tag ([""] when unknown), in one call. *)
