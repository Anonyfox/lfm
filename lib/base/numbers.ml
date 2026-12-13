(* CLDR's latn number symbols (group, decimal) and minimumGroupingDigits, by language and region. *)

let nbsp = "\u{00A0}"
let nnbsp = "\u{202F}"
let apostrophe = "\u{2019}"
let english = (",", ".")
let comma = (".", ",")
let space = (nbsp, ",")

let marks tag =
  let region = Lang_tag.region tag in
  match (Lang_tag.primary tag, region) with
  | ("de" | "it" | "rm" | "en" | "gsw"), Some ("CH" | "LI") -> (apostrophe, ".")
  | "fr", Some "CH" -> (nnbsp, ",")
  | "de", Some "AT" -> space
  | "pt", Some ("PT" | "AO" | "MZ" | "CV") -> space
  | "fr", Some "CA" -> space
  | "en", Some "ZA" -> space
  | "es", Some ("MX" | "US" | "419" | "PR" | "DO" | "GT" | "HN" | "NI" | "PA" | "SV" | "CU" | "PE")
    ->
      english
  | "fr", _ -> (nnbsp, ",")
  | ( ( "de" | "es" | "it" | "pt" | "nl" | "da" | "tr" | "ro" | "el" | "id" | "hr" | "sl" | "sr"
      | "ca" | "is" | "vi" | "gl" | "eu" | "az" | "mk" | "bs" ),
      _ ) ->
      comma
  | ( ( "sv" | "nb" | "nn" | "no" | "fi" | "pl" | "cs" | "sk" | "ru" | "uk" | "be" | "bg" | "hu"
      | "lt" | "lv" | "et" | "ka" | "hy" | "kk" | "sq" ),
      _ ) ->
      space
  | _ -> english

let minimum_grouping tag =
  match (Lang_tag.primary tag, Lang_tag.region tag) with
  | "pt", Some "PT" -> 2
  | ("es" | "pl" | "bg" | "lv"), _ -> 2
  | _ -> 1

let digits ?(group = true) ?minimum ~lang whole frac =
  let sep, mark = marks lang in
  let minimum = match minimum with Some m -> m | None -> minimum_grouping lang in
  let n = String.length whole in
  let grouped =
    if (not group) || n < minimum + 3 then whole
    else
      let b = Buffer.create (n + (n / 3 * String.length sep)) in
      String.iteri
        (fun i c ->
          if i > 0 && (n - i) mod 3 = 0 then Buffer.add_string b sep;
          Buffer.add_char b c)
        whole;
      Buffer.contents b
  in
  if frac = "" then grouped else grouped ^ mark ^ frac

let format ?group ?(minus = "-") ~lang ~decimals v =
  let decimals = max 0 (min 12 decimals) in
  let s = Printf.sprintf "%.*f" decimals (Float.abs v) in
  let whole, frac =
    match String.index_opt s '.' with
    | Some i -> (String.sub s 0 i, String.sub s (i + 1) (String.length s - i - 1))
    | None -> (s, "")
  in
  let body = digits ?group ~lang whole frac in
  if v < 0. && String.exists (fun c -> c >= '1' && c <= '9') s then minus ^ body else body

let count n =
  let s = digits ~minimum:1 ~lang:"en" (string_of_int (abs n)) "" in
  if n < 0 then "-" ^ s else s

let%test "each language's marks, its regions' too, and English for an unknown one" =
  List.map (fun l -> format ~lang:l ~decimals:2 1234567.891)
    [ "en"; "DE"; "de-CH"; "de-AT"; "fr"; "fr-CH"; "es"; "es-MX"; "pt-BR"; "pt-PT"; "sv"; "ar"; "xx" ]
  = [
      "1,234,567.89"; "1.234.567,89"; "1\u{2019}234\u{2019}567.89"; "1\u{00A0}234\u{00A0}567,89";
      "1\u{202F}234\u{202F}567,89"; "1\u{202F}234\u{202F}567,89"; "1.234.567,89"; "1,234,567.89";
      "1.234.567,89"; "1\u{00A0}234\u{00A0}567,89"; "1\u{00A0}234\u{00A0}567,89"; "1,234,567.89";
      "1,234,567.89";
    ]
[@@ocamlformat "disable"]

let%test "four digits stay whole where CLDR says so, and grouping can be turned off" =
  format ~lang:"es" ~decimals:0 1234. = "1234"
  && format ~lang:"es" ~decimals:0 12345. = "12.345"
  && format ~lang:"de" ~decimals:0 1234. = "1.234"
  && digits ~minimum:1 ~lang:"es" "1234" "" = "1.234"
  && format ~group:false ~lang:"en" ~decimals:1 1234.5 = "1234.5"

let%test "a negative that rounds to zero has no sign" =
  format ~minus:"\u{2212}" ~lang:"en" ~decimals:1 (-0.04) = "0.0"
  && format ~minus:"\u{2212}" ~lang:"en" ~decimals:1 (-0.06) = "\u{2212}0.1"

let%test "counts group every thousand, past a million too" =
  List.map count [ 0; 999; 1000; 1240; 1048576; -12345 ]
  = [ "0"; "999"; "1,000"; "1,240"; "1,048,576"; "-12,345" ]
