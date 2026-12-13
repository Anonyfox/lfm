type quotes = {
  ldq : string;
  rdq : string;
  lsq : string;
  rsq : string;
  apos : string;
  endash : string;
  emdash : string;
  ellipsis : string;
  laq : string;
  raq : string;
}

let english =
  {
    ldq = "\u{201C}";
    rdq = "\u{201D}";
    lsq = "\u{2018}";
    rsq = "\u{2019}";
    apos = "\u{2019}";
    endash = "\u{2013}";
    emdash = "\u{2014}";
    ellipsis = "\u{2026}";
    laq = "\u{AB}";
    raq = "\u{BB}";
  }

(* Narrow no-break spaces inside French guillemets, so a line never breaks inside them. *)
let marks =
  [
    ("de-ch", ("\u{AB}", "\u{BB}", "\u{2039}", "\u{203A}"));
    ("de-li", ("\u{AB}", "\u{BB}", "\u{2039}", "\u{203A}"));
    ("pt-pt", ("\u{AB}", "\u{BB}", "\u{201C}", "\u{201D}"));
    ("de", ("\u{201E}", "\u{201C}", "\u{201A}", "\u{2018}"));
    ("cs", ("\u{201E}", "\u{201C}", "\u{201A}", "\u{2018}"));
    ("sk", ("\u{201E}", "\u{201C}", "\u{201A}", "\u{2018}"));
    ("fr", ("\u{AB}\u{202F}", "\u{202F}\u{BB}", "\u{2039}\u{202F}", "\u{202F}\u{203A}"));
    ("es", ("\u{AB}", "\u{BB}", "\u{201C}", "\u{201D}"));
    ("it", ("\u{AB}", "\u{BB}", "\u{201C}", "\u{201D}"));
    ("pl", ("\u{201E}", "\u{201D}", "\u{201A}", "\u{2019}"));
    ("nl", ("\u{201E}", "\u{201D}", "\u{2018}", "\u{2019}"));
    ("hu", ("\u{201E}", "\u{201D}", "\u{2018}", "\u{2019}"));
    ("ro", ("\u{201E}", "\u{201D}", "\u{2018}", "\u{2019}"));
    ("ru", ("\u{AB}", "\u{BB}", "\u{201E}", "\u{201C}"));
    ("uk", ("\u{AB}", "\u{BB}", "\u{201E}", "\u{201C}"));
    ("nb", ("\u{AB}", "\u{BB}", "\u{2018}", "\u{2019}"));
    ("no", ("\u{AB}", "\u{BB}", "\u{2018}", "\u{2019}"));
    ("sv", ("\u{201D}", "\u{201D}", "\u{2019}", "\u{2019}"));
    ("fi", ("\u{201D}", "\u{201D}", "\u{2019}", "\u{2019}"));
    ("da", ("\u{BB}", "\u{AB}", "\u{203A}", "\u{2039}"));
  ]

let quotes tag =
  let whole = String.lowercase_ascii (String.map (function '_' -> '-' | c -> c) tag) in
  match
    match List.assoc_opt whole marks with
    | Some _ as m -> m
    | None -> List.assoc_opt (Lfm_base.Lang_tag.primary tag) marks
  with
  | Some (ldq, rdq, lsq, rsq) -> { english with ldq; rdq; lsq; rsq }
  | None -> english

let units =
  [ "\u{20AC}"; "$"; "\u{A3}"; "\u{A5}"; "EUR"; "USD"; "GBP"; "CHF"; "%"; "\u{2030}"; "\u{B0}C";
    "\u{B0}F"; "\u{B0}"; "kg"; "g"; "mg"; "km"; "m"; "cm"; "mm"; "m\u{B2}"; "m\u{B3}"; "ml"; "cl";
    "l"; "h"; "min"; "s"; "ms"; "Uhr"; "Std."; "Min."; "am"; "pm"; "kWh"; "kW"; "W"; "V"; "Hz";
    "px"; "KB"; "MB"; "GB"; "TB"; "km/h"; "mph"; "x"; "\u{D7}" ]
[@@ocamlformat "disable"]

let relations = [ "="; "<"; ">"; "\u{2264}"; "\u{2265}"; "\u{00B1}"; "\u{2248}"; "\u{00D7}" ]

let tie_relations s =
  List.fold_left
    (fun s op -> Lfm_base.Text.replace_all s ~sub:(" " ^ op ^ " ") ~by:("\u{A0}" ^ op ^ "\u{A0}"))
    s relations

let%test "quotes by whole tag, then language, then English" =
  (quotes "de").ldq = "\u{201E}" && (quotes "DE-ch").ldq = "\u{AB}"
  && (quotes "de-AT").ldq = "\u{201E}"
  && (quotes "fr-CA").rdq = "\u{202F}\u{BB}"
  && (quotes "es").lsq = "\u{201C}" && (quotes "pt-PT").ldq = "\u{AB}"
  && (quotes "pt-BR").ldq = "\u{201C}"
  && quotes "ja" = english

let%test "relations stay whole, other spaces break" =
  tie_relations "p < .001 and n = 15, a-b" = "p\u{A0}<\u{A0}.001 and n\u{A0}=\u{A0}15, a-b"
