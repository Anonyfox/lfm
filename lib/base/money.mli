(** Prices as Stripe charges them: a whole number of minor units in a currency, and how many minor
    units make one major unit. Decimal prices are compared exactly, as text, never as floats. *)

val scale : string -> int option
(** Minor units per major unit for an ISO 4217 code (any case), with Stripe's charge units where
    they differ (zero-decimal MGA; ISK and UGX in hundredths); [None] for a code lfm does not know.
*)

val decimal : string -> string option
(** A machine-readable decimal ([12], [12.50], [-3], [1.2e3]) in canonical form ([1200], [12.5]);
    [None] for anything else (symbols, grouping, more than 128 characters, exponents past 18). *)

val of_minor : int -> int -> string
(** [of_minor amount scale]: the canonical decimal of [amount / scale]. *)

val decimal_of_minor : int -> int -> string
(** [decimal_of_minor amount scale]: [amount / scale] with every decimal place of the currency
    ([12.50], [-0.50], [1200]), as prices are shown. *)

val show : int -> string -> int option -> string
(** [show amount currency scale]: [12.50 EUR], [1200 JPY]. *)

val minor_of_written : string -> int -> int option
(** An amount as people write it ([12], [12,00], [1.200,50], [1 200]), in minor units of [scale]; a
    separator before exactly three digits groups thousands, before one or two marks decimals. *)

val find_amounts : string -> (int * int) list
(** Where amounts are written in a lowercase text: start and end offsets. *)

val tokens : string -> string list
(** How a currency is written next to an amount ([€], [eur], [euro] for EUR). *)
