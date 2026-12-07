(** The defaults text-to-page generators fall back to: accent colours, kit themes, typefaces, mock
    window dots and stand-in image hosts. Visitors read them as generated (section 13). *)

type named = { name : string; color : Color.t }

val accents : named list
(** Tailwind's indigo, violet and purple 400 to 700, in the hex (v3) and OKLCH (v4) generations, and
    Bootstrap's primary blue. *)

val nearest : ?limit:float -> named list -> Color.t -> named option
(** The first stock colour closer than [limit] (default 0.02, OKLab). *)

val purpleish : Color.t -> bool
(** A saturated violet to magenta: the hue band of generated gradients and accents. *)

val window_controls : named list list
(** The red, yellow and green dots of a mocked macOS window, in that order. *)

val family : string -> string
(** A font-family name normalised: lowercase, without quotes. *)

val first_family : string -> string
(** The first family of a [font-family] list, normalised. *)

val generic_sans : string -> bool

val families : string list
(** Every family the stock lists name: the generic sans, the generator display roster and mono. *)

val display : string -> bool
val mono : string -> bool

val kit_token : string -> bool
(** A custom property value that is an untouched shadcn/ui theme token (slate, zinc, neutral). *)

val stand_in_host : string -> string option
(** The placeholder or stock-photo host a URL or CSS value names, if it does. *)
