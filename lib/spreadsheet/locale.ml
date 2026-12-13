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

let%test "Letter where the dollar is, A4 elsewhere" =
  paper "USD" = 1 && paper "CAD" = 1 && paper "EUR" = 9 && paper "MXN" = 9

let%test "a refusal in each of lfm's languages, by region too, English otherwise" =
  refusal ~language:"de-AT" `Number = "Bitte eine Zahl eingeben."
  && refusal ~language:"pl" `Date = "Wpisz datę."
  && refusal ~language:"sv" `Number = "Enter a number."
  && List.for_all (fun (_, (n, d)) -> String.length n < 60 && String.length d < 60) refusals
