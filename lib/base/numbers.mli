(** Numbers as a language writes them, with Latin digits: the group and decimal marks CLDR gives
    each locale ([1,234.5] in English, [1.234,5] in German, [1’234.5] in Swiss German, [1 234,5] in
    French with a narrow no-break space). Papers, charts, spreadsheet previews and lfm's own
    messages all read their marks here. *)

val marks : string -> string * string
(** [marks tag]: the group mark and the decimal mark for a BCP 47 language tag, by its language and
    region; English's for a language lfm does not know. *)

val minimum_grouping : string -> int
(** The fewest integer digits CLDR groups for the language: 2 where a four-digit number stays whole
    ([1234] in Spanish and Polish, [12.345] grouped), else 1. *)

val digits : ?group:bool -> ?minimum:int -> lang:string -> string -> string -> string
(** [digits ~lang whole frac]: the integer digits [whole] with the language's group marks (none when
    [group] is false or [whole] has fewer than [minimum + 3] digits; [minimum] defaults to
    {!minimum_grouping}), then its decimal mark and [frac] when [frac] is not empty. *)

val format : ?group:bool -> ?minus:string -> lang:string -> decimals:int -> float -> string
(** [v] rounded to [decimals] places (0 to 12) as {!digits} writes it, after [minus] (default ["-"])
    when it is negative and does not round to zero. *)

val count : int -> string
(** A count in lfm's own English messages: [1,240], [1,048,576]. *)
