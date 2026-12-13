(* The symbol and its place per currency; the locale tag after the symbol pins it (409 en-US, 407
   de-DE, 809 en-GB, 807 de-CH, 1009 en-CA, C09 en-AU, 415 pl-PL, 416 pt-BR, 80A es-MX). *)
let positive =
  [
    ("USD", {|[$$-409]#,##0.00|});
    ("EUR", {|#,##0.00\ [$€-407]|});
    ("GBP", {|[$£-809]#,##0.00|});
    ("CHF", {|[$CHF-807]\ #,##0.00|});
    ("CAD", {|[$$-1009]#,##0.00|});
    ("AUD", {|[$$-C09]#,##0.00|});
    ("PLN", {|#,##0.00\ [$zł-415]|});
    ("BRL", {|[$R$-416]\ #,##0.00|});
    ("MXN", {|[$$-80A]#,##0.00|});
  ]

let currencies = List.map fst positive

(* A zero shows as a dash, so a month without spending reads as empty, not as a column of 0.00. *)
let money_format c = Option.map (fun f -> f ^ ";-" ^ f ^ {|;"–"|}) (List.assoc_opt c positive)

let date_format ~language ~currency =
  let lang =
    match String.index_opt language '-' with Some i -> String.sub language 0 i | None -> language
  in
  match (String.lowercase_ascii lang, currency) with
  | "en", ("USD" | "CAD") -> "m/d/yyyy"
  | ("fr" | "it"), "CHF" -> "dd.mm.yyyy"
  | "fr", "CAD" -> "yyyy-mm-dd"
  | ("de" | "pl" | "da" | "fi" | "nb" | "cs" | "ru" | "tr"), _ -> "dd.mm.yyyy"
  | "nl", _ -> "dd-mm-yyyy"
  | ("sv" | "ja" | "zh" | "ko"), _ -> "yyyy-mm-dd"
  | _ -> "dd/mm/yyyy"

(* Short and in the imperative the apps' own messages use. *)
let refusals =
  [
    ("en", ("Enter a number.", "Enter a date."));
    ("de", ("Bitte eine Zahl eingeben.", "Bitte ein Datum eingeben."));
    ("fr", ("Saisissez un nombre.", "Saisissez une date."));
    ("es", ("Introduce un número.", "Introduce una fecha."));
    ("it", ("Inserisci un numero.", "Inserisci una data."));
    ("nl", ("Voer een getal in.", "Voer een datum in."));
    ("pt", ("Insira um número.", "Insira uma data."));
    ("pl", ("Wpisz liczbę.", "Wpisz datę."));
  ]

let refusal ~language kind =
  let lang =
    match String.index_opt language '-' with Some i -> String.sub language 0 i | None -> language
  in
  let number, date =
    Option.value ~default:(List.assoc "en" refusals)
      (List.assoc_opt (String.lowercase_ascii lang) refusals)
  in
  match kind with `Number -> number | `Date -> date

let show_date format serial =
  let d = Serial.to_date serial in
  let b = Buffer.create 10 in
  let n = String.length format in
  let rec go i =
    if i < n then
      let run c =
        let j = ref i in
        while !j < n && format.[!j] = c do
          incr j
        done;
        !j - i
      in
      match format.[i] with
      | ('d' | 'm' | 'y') as c ->
          let k = run c in
          let v = match c with 'd' -> d.day | 'm' -> d.month | _ -> d.year in
          Buffer.add_string b
            (if c = 'y' && k <= 2 then Printf.sprintf "%02d" (v mod 100)
             else if k >= 2 then Printf.sprintf "%0*d" k v
             else string_of_int v);
          go (i + k)
      | c ->
          Buffer.add_char b c;
          go (i + 1)
  in
  go 0;
  Buffer.contents b

(* ── Values as the edition's readers see them: the preview and the listing images ── *)

let base_lang language =
  String.lowercase_ascii
    (match String.index_opt language '-' with
    | Some i -> String.sub language 0 i
    | None -> language)

(* Digit grouping and the decimal mark of the edition's language, as a spreadsheet app set to it
   shows them; a Swiss edition groups with an apostrophe. *)
let marks ~language =
  let region =
    match String.index_opt language '-' with
    | Some i ->
        String.uppercase_ascii (String.sub language (i + 1) (String.length language - i - 1))
    | None -> ""
  in
  if region = "CH" then ("\xe2\x80\x99", ".")
  else
    match base_lang language with
    | "de" | "es" | "it" | "pt" | "nl" | "da" | "id" | "tr" | "ro" -> (".", ",")
    | "fr" | "pl" | "cs" | "sv" | "fi" | "nb" | "ru" | "uk" | "sk" -> ("\xc2\xa0", ",")
    | _ -> (",", ".")

let grouped ~language ~digits f =
  let group, decimal = marks ~language in
  (* Rounded half away from zero at the 15 digits a value shows, as the apps round: 0.105 is 11 %,
     not the 10 its binary residue 0.10499… would give. *)
  let shown = Float.abs (float_of_string (Printf.sprintf "%.15g" f)) in
  let s = Printf.sprintf "%.*f" digits (Decimal.round Half_away shown digits) in
  let whole, frac =
    match String.index_opt s '.' with
    | Some i -> (String.sub s 0 i, String.sub s (i + 1) (String.length s - i - 1))
    | None -> (s, "")
  in
  let b = Buffer.create 24 in
  let n = String.length whole in
  String.iteri
    (fun i c ->
      if i > 0 && (n - i) mod 3 = 0 then Buffer.add_string b group;
      Buffer.add_char b c)
    whole;
  if frac <> "" then (
    Buffer.add_string b decimal;
    Buffer.add_string b frac);
  (* A value that rounds to zero shows no sign, as the apps show it. *)
  if f < 0. && Float.abs f >= 0.5 *. (10. ** -.float_of_int digits) then "-" ^ Buffer.contents b
  else Buffer.contents b

(* The currency symbol and whether it stands before the amount, read from the money format itself:
   [$SYMBOL-tag] and the separator next to it. *)
let symbol currency =
  match List.assoc_opt currency positive with
  | None -> ("", true, "")
  | Some f -> (
      match (Lfm_base.Text.find f "[$", String.index_opt f '-') with
      | Some a, Some d when d > a ->
          let sym = String.sub f (a + 2) (d - a - 2) in
          let before = a = 0 in
          let spaced = Lfm_base.Text.contains f "\\ " in
          (sym, before, if spaced then " " else "")
      | _ -> ("", true, ""))

let show_money ~language ~currency f =
  if Float.abs f < 0.005 then "\xe2\x80\x93"
  else
    let n = grouped ~language ~digits:2 f in
    let sym, before, space = symbol currency in
    let neg = String.length n > 0 && n.[0] = '-' in
    let abs = if neg then String.sub n 1 (String.length n - 1) else n in
    (if neg then "-" else "") ^ if before then sym ^ space ^ abs else abs ^ space ^ sym

let show_percent ~language f = grouped ~language ~digits:0 (f *. 100.) ^ "%"

(* The General format with the edition's decimal mark: no grouping, up to ten significant digits,
   as a column of the default width shows a number. *)
let show_general ~language f =
  let s =
    if f = 0. then "0"
    else if Float.is_integer f && Float.abs f < 1e11 then Printf.sprintf "%.0f" f
    else Printf.sprintf "%.10g" f
  in
  let _, decimal = marks ~language in
  if decimal = "." then s else String.map (fun c -> if c = '.' then decimal.[0] else c) s

let paper = function "USD" | "CAD" -> 1 | _ -> 9

let%test "every currency has one money format, a dash for zero" =
  List.for_all
    (fun c ->
      match money_format c with
      | Some f -> List.length (String.split_on_char ';' f) = 3 && Lfm_base.Text.contains f "–"
      | None -> false)
    currencies
  && money_format "JPY" = None

let%test "dates per language and currency, and as the preview shows them" =
  let serial = Serial.of_date 2026 10 3 in
  let shown language currency = show_date (date_format ~language ~currency) serial in
  List.for_all
    (fun (l, c, want) -> shown l c = want)
    [
      ("en", "USD", "10/3/2026");
      ("en", "CAD", "10/3/2026");
      ("en", "GBP", "03/10/2026");
      ("en-AU", "AUD", "03/10/2026");
      ("de", "EUR", "03.10.2026");
      ("de-CH", "CHF", "03.10.2026");
      ("fr", "EUR", "03/10/2026");
      ("fr", "CHF", "03.10.2026");
      ("fr-CA", "CAD", "2026-10-03");
      ("it", "EUR", "03/10/2026");
      ("es", "MXN", "03/10/2026");
      ("pt", "BRL", "03/10/2026");
      ("nl", "EUR", "03-10-2026");
      ("pl", "PLN", "03.10.2026");
    ]

let%test "money, percents and numbers as each edition's readers see them" =
  List.for_all
    (fun (got, want) ->
      if got <> want then prerr_endline (Printf.sprintf "%S <> %S" got want);
      got = want)
    [
      (show_money ~language:"en" ~currency:"USD" 1234.5, "$1,234.50");
      (show_money ~language:"en" ~currency:"USD" (-12.), "-$12.00");
      (show_money ~language:"de" ~currency:"EUR" 1234.5, "1.234,50 \xe2\x82\xac");
      (show_money ~language:"de" ~currency:"EUR" 0.001, "\xe2\x80\x93");
      (show_money ~language:"de-CH" ~currency:"CHF" 1234.5, "CHF 1\xe2\x80\x99234.50");
      (show_money ~language:"pt" ~currency:"BRL" 2., "R$ 2,00");
      (show_money ~language:"pl" ~currency:"PLN" 1000., "1\xc2\xa0000,00 z\xc5\x82");
      (show_money ~language:"en" ~currency:"GBP" (-0.001), "\xe2\x80\x93");
      (show_percent ~language:"en" 0.105, "11%");
      (show_money ~language:"en" ~currency:"USD" 2.675, "$2.68");
      (show_general ~language:"de" 2.5, "2,5");
      (show_general ~language:"en" 1234., "1234");
    ]

let%test "Letter where the dollar is, A4 elsewhere" =
  paper "USD" = 1 && paper "CAD" = 1 && paper "EUR" = 9 && paper "MXN" = 9

let%test "a refusal in each of lfm's languages, by region too, English otherwise" =
  refusal ~language:"de-AT" `Number = "Bitte eine Zahl eingeben."
  && refusal ~language:"pl" `Date = "Wpisz datę."
  && refusal ~language:"sv" `Number = "Enter a number."
  && List.for_all (fun (_, (n, d)) -> String.length n < 60 && String.length d < 60) refusals
