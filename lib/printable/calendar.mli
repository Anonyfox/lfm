(** [calendar(first, months=12, start="monday")]: a run of months for planner pages, computed, never
    typed. Every month, week and day has an id to link to ([m2027-01], [w2027-05], [d2027-01-05]);
    week ids follow ISO weeks, so Monday and Sunday weeks of one span share them. *)

val make :
  lang:string -> string -> months:int -> start:string -> (Lfm_tmpl.Value.t, string * string) result
(** [first] is a year ([2027]) or a month ([2027-08]); 1 to 36 months; [start] is [monday] or
    [sunday]. Names in the language (en, de, fr, es, it, pt, nl, pl; others get English). *)

val shape : Lfm_tmpl.Shape.t
