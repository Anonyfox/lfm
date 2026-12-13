(** How an edition writes money, dates and paper (rewrite/spreadsheet.md 3.1): one money format per
    currency with its symbol pinned by a locale tag, so a copy opened anywhere shows the edition's
    money (digit grouping still follows the viewer's locale), zero shown as a dash; one date table
    by language and currency, shared by the file, the preview and the images. *)

val currencies : string list
(** USD, EUR, GBP, CHF, CAD, AUD, PLN, BRL, MXN. *)

val money_format : string -> string option
(** The number format of a currency: positive, negative and zero (a dash) sections. *)

val date_format : language:string -> currency:string -> string
(** As the edition's readers write a date, not as the opening computer's short date (which turns
    10/1/2026 into 10/1/26): [m/d/yyyy] for English in dollars, [dd.mm.yyyy] in German, Polish and
    Swiss French or Italian, [yyyy-mm-dd] in Canadian French, [dd-mm-yyyy] in Dutch, [dd/mm/yyyy]
    otherwise. *)

val show_date : string -> int -> string
(** [show_date format serial]: the date as the format shows it, for previews and images. *)

val refusal : language:string -> [ `Number | `Date ] -> string
(** What Excel says when a number or date input is given something else ("Enter a number."), in the
    edition's language: en, de, fr, es, it, nl, pt, pl; English for any other. *)

val paper : string -> int
(** Excel's paper number for a currency's edition: 1 (US Letter) for USD and CAD, 9 (A4) otherwise.
*)

val show_money : language:string -> currency:string -> float -> string
(** A money value as the edition's money format shows it, with the digit grouping and decimal mark
    of its language: [$1,234.50], [1.234,50 €], [CHF 1’234.50]; a dash for zero. *)

val show_percent : language:string -> float -> string
(** As the built-in percent format shows it: [11%]. *)

val show_general : language:string -> float -> string
(** As the General format shows a number in a column of the default width: no grouping, up to ten
    significant digits, the language's decimal mark. *)
