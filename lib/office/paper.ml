(* Ported from Go lfm's internal/paper. *)

type t = {
  key : string;
  label : string;
  width_mm : float;
  height_mm : float;
  width_tw : int;
  height_tw : int;
}

let twips mm = Float.to_int (Float.round (mm *. 1440. /. 25.4))

let make key label w h =
  { key; label; width_mm = w; height_mm = h; width_tw = twips w; height_tw = twips h }

let a4 = make "a4" "A4" 210. 297.
let letter = make "letter" "US Letter" 215.9 279.4
let all = [ a4; letter ]
let find key = List.find_opt (fun p -> p.key = key) all
let label key = match find key with Some p -> p.label | None -> String.uppercase_ascii key
let defaults = function "en" | "en-us" | "en-ca" | "es-us" -> [ "letter"; "a4" ] | _ -> [ "a4" ]

let%test "defaults by language" =
  defaults "en" = [ "letter"; "a4" ]
  && defaults "es-us" = [ "letter"; "a4" ]
  && defaults "de" = [ "a4" ]
  && defaults "en-gb" = [ "a4" ]

let%test "labels and Word's page sizes" =
  label "letter" = "US Letter"
  && label "a4" = "A4"
  && label "a5" = "A5"
  && (a4.width_tw, a4.height_tw, letter.width_tw, letter.height_tw) = (11906, 16838, 12240, 15840)
