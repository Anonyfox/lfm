module V = Lfm_tmpl.Value

(* Days since 1970-01-01 of a civil date, and back (H. Hinnant's algorithms). *)
let days_of_civil y m d =
  let y = if m <= 2 then y - 1 else y in
  let era = (if y >= 0 then y else y - 399) / 400 in
  let yoe = y - (era * 400) in
  let mp = (m + 9) mod 12 in
  let doy = (((153 * mp) + 2) / 5) + d - 1 in
  let doe = (yoe * 365) + (yoe / 4) - (yoe / 100) + doy in
  (era * 146097) + doe - 719468

let civil_of_days z =
  let z = z + 719468 in
  let era = (if z >= 0 then z else z - 146096) / 146097 in
  let doe = z - (era * 146097) in
  let yoe = (doe - (doe / 1460) + (doe / 36524) - (doe / 146096)) / 365 in
  let doy = doe - ((365 * yoe) + (yoe / 4) - (yoe / 100)) in
  let mp = ((5 * doy) + 2) / 153 in
  let d = doy - (((153 * mp) + 2) / 5) + 1 in
  let m = if mp < 10 then mp + 3 else mp - 9 in
  ((yoe + (era * 400) + if m <= 2 then 1 else 0), m, d)

(* 0 is Sunday: 1970-01-01 was a Thursday. *)
let weekday z = ((z mod 7) + 7 + 4) mod 7

(* The ISO year and week of the week holding [z], read from that week's Thursday. *)
let iso_week z =
  let thursday = z - ((weekday z + 6) mod 7) + 3 in
  let y, _, _ = civil_of_days thursday in
  (y, ((thursday - days_of_civil y 1 1) / 7) + 1)

let months_of = function
  | "de" ->
      [|
        ("Januar", "Jan");
        ("Februar", "Feb");
        ("März", "Mär");
        ("April", "Apr");
        ("Mai", "Mai");
        ("Juni", "Jun");
        ("Juli", "Jul");
        ("August", "Aug");
        ("September", "Sep");
        ("Oktober", "Okt");
        ("November", "Nov");
        ("Dezember", "Dez");
      |]
  | "fr" ->
      [|
        ("janvier", "janv.");
        ("février", "févr.");
        ("mars", "mars");
        ("avril", "avr.");
        ("mai", "mai");
        ("juin", "juin");
        ("juillet", "juil.");
        ("août", "août");
        ("septembre", "sept.");
        ("octobre", "oct.");
        ("novembre", "nov.");
        ("décembre", "déc.");
      |]
  | "es" ->
      [|
        ("enero", "ene");
        ("febrero", "feb");
        ("marzo", "mar");
        ("abril", "abr");
        ("mayo", "may");
        ("junio", "jun");
        ("julio", "jul");
        ("agosto", "ago");
        ("septiembre", "sept");
        ("octubre", "oct");
        ("noviembre", "nov");
        ("diciembre", "dic");
      |]
  | "it" ->
      [|
        ("gennaio", "gen");
        ("febbraio", "feb");
        ("marzo", "mar");
        ("aprile", "apr");
        ("maggio", "mag");
        ("giugno", "giu");
        ("luglio", "lug");
        ("agosto", "ago");
        ("settembre", "set");
        ("ottobre", "ott");
        ("novembre", "nov");
        ("dicembre", "dic");
      |]
  | "pt" ->
      [|
        ("janeiro", "jan");
        ("fevereiro", "fev");
        ("março", "mar");
        ("abril", "abr");
        ("maio", "mai");
        ("junho", "jun");
        ("julho", "jul");
        ("agosto", "ago");
        ("setembro", "set");
        ("outubro", "out");
        ("novembro", "nov");
        ("dezembro", "dez");
      |]
  | "nl" ->
      [|
        ("januari", "jan");
        ("februari", "feb");
        ("maart", "mrt");
        ("april", "apr");
        ("mei", "mei");
        ("juni", "jun");
        ("juli", "jul");
        ("augustus", "aug");
        ("september", "sep");
        ("oktober", "okt");
        ("november", "nov");
        ("december", "dec");
      |]
  | "pl" ->
      [|
        ("styczeń", "sty");
        ("luty", "lut");
        ("marzec", "mar");
        ("kwiecień", "kwi");
        ("maj", "maj");
        ("czerwiec", "cze");
        ("lipiec", "lip");
        ("sierpień", "sie");
        ("wrzesień", "wrz");
        ("październik", "paź");
        ("listopad", "lis");
        ("grudzień", "gru");
      |]
  | _ ->
      [|
        ("January", "Jan");
        ("February", "Feb");
        ("March", "Mar");
        ("April", "Apr");
        ("May", "May");
        ("June", "Jun");
        ("July", "Jul");
        ("August", "Aug");
        ("September", "Sep");
        ("October", "Oct");
        ("November", "Nov");
        ("December", "Dec");
      |]

(* From Sunday, as [weekday] counts. *)
let weekdays_of = function
  | "de" ->
      [|
        ("Sonntag", "So");
        ("Montag", "Mo");
        ("Dienstag", "Di");
        ("Mittwoch", "Mi");
        ("Donnerstag", "Do");
        ("Freitag", "Fr");
        ("Samstag", "Sa");
      |]
  | "fr" ->
      [|
        ("dimanche", "dim.");
        ("lundi", "lun.");
        ("mardi", "mar.");
        ("mercredi", "mer.");
        ("jeudi", "jeu.");
        ("vendredi", "ven.");
        ("samedi", "sam.");
      |]
  | "es" ->
      [|
        ("domingo", "dom");
        ("lunes", "lun");
        ("martes", "mar");
        ("miércoles", "mié");
        ("jueves", "jue");
        ("viernes", "vie");
        ("sábado", "sáb");
      |]
  | "it" ->
      [|
        ("domenica", "dom");
        ("lunedì", "lun");
        ("martedì", "mar");
        ("mercoledì", "mer");
        ("giovedì", "gio");
        ("venerdì", "ven");
        ("sabato", "sab");
      |]
  | "pt" ->
      [|
        ("domingo", "dom");
        ("segunda-feira", "seg");
        ("terça-feira", "ter");
        ("quarta-feira", "qua");
        ("quinta-feira", "qui");
        ("sexta-feira", "sex");
        ("sábado", "sáb");
      |]
  | "nl" ->
      [|
        ("zondag", "zo");
        ("maandag", "ma");
        ("dinsdag", "di");
        ("woensdag", "wo");
        ("donderdag", "do");
        ("vrijdag", "vr");
        ("zaterdag", "za");
      |]
  | "pl" ->
      [|
        ("niedziela", "nd");
        ("poniedziałek", "pn");
        ("wtorek", "wt");
        ("środa", "śr");
        ("czwartek", "cz");
        ("piątek", "pt");
        ("sobota", "sb");
      |]
  | _ ->
      [|
        ("Sunday", "Sun");
        ("Monday", "Mon");
        ("Tuesday", "Tue");
        ("Wednesday", "Wed");
        ("Thursday", "Thu");
        ("Friday", "Fri");
        ("Saturday", "Sat");
      |]

let base lang = String.lowercase_ascii (List.hd (String.split_on_char '-' lang))
let name (n, s) = V.Map [ ("name", V.Str n); ("short", V.Str s) ]

let bad_first first =
  Error
    ( Printf.sprintf "calendar's first is %s, not a year like 2027 or a month like 2027-08."
        (Lfm_base.Text.quote first),
      "Write calendar(\"2027\") or calendar(\"2027-08\")." )

let make ~lang first ~months ~start =
  let parsed =
    match String.split_on_char '-' first with
    | [ y ] -> Option.map (fun y -> (y, 1)) (int_of_string_opt y)
    | [ y; m ] when String.length m = 2 -> (
        match (int_of_string_opt y, int_of_string_opt m) with
        | Some y, Some m when m >= 1 && m <= 12 -> Some (y, m)
        | _ -> None)
    | _ -> None
  in
  match (parsed, String.lowercase_ascii start) with
  | Some (y, _), _ when y < 1900 || y > 2200 -> bad_first first
  | None, _ -> bad_first first
  | _ when months < 1 || months > 36 ->
      Error
        ( Printf.sprintf "calendar spans %d months; it takes 1 to 36." months,
          "Use months=12, or split the planner." )
  | Some (y0, m0), (("monday" | "sunday") as s) ->
      let first_wd = if s = "monday" then 1 else 0 in
      let mnames = months_of (base lang) and wnames = weekdays_of (base lang) in
      let begin_ = days_of_civil y0 m0 1 in
      let add_months y m k =
        let t = (y * 12) + (m - 1) + k in
        (t / 12, (t mod 12) + 1)
      in
      let y1, m1 = add_months y0 m0 months in
      let end_ = days_of_civil y1 m1 1 in
      let week_start z = z - ((weekday z - first_wd + 7) mod 7) in
      let week_id z =
        let y, w = iso_week (week_start z + ((4 - first_wd + 7) mod 7)) in
        Printf.sprintf "w%d-%02d" y w
      in
      let day ?(in_range = fun z -> z >= begin_ && z < end_) z =
        let y, m, d = civil_of_days z in
        V.Map
          [
            ("id", V.Str (Printf.sprintf "d%04d-%02d-%02d" y m d));
            ("date", V.Str (Printf.sprintf "%04d-%02d-%02d" y m d));
            ("day", V.Int d);
            ("month", V.Int m);
            ("year", V.Int y);
            ("weekday", name wnames.(weekday z));
            ("week", V.Str (week_id z));
            ("in_range", V.Bool (in_range z));
          ]
      in
      let week ?in_range z =
        let s = week_start z in
        let y, n = iso_week (s + ((4 - first_wd + 7) mod 7)) in
        V.Map
          [
            ("id", V.Str (week_id s));
            ("number", V.Int n);
            ("year", V.Int y);
            ("days", V.List (List.init 7 (fun i -> day ?in_range (s + i))));
          ]
      in
      let days = List.init (end_ - begin_) (fun i -> begin_ + i) in
      let weeks =
        let rec go acc z =
          if z >= end_ then List.rev acc else go (week z :: acc) (week_start z + 7)
        in
        go [] begin_
      in
      let month k =
        let y, m = add_months y0 m0 k in
        let a = days_of_civil y m 1 in
        let ny, nm = add_months y m 1 in
        let b = days_of_civil ny nm 1 in
        let in_range z = z >= a && z < b in
        let rows =
          let rec go acc z =
            if z >= b then List.rev acc else go (week ~in_range z :: acc) (week_start z + 7)
          in
          go [] a
        in
        V.Map
          [
            ("id", V.Str (Printf.sprintf "m%04d-%02d" y m));
            ("year", V.Int y);
            ("number", V.Int m);
            ("name", V.Str (fst mnames.(m - 1)));
            ("short", V.Str (snd mnames.(m - 1)));
            ("rows", V.List rows);
            ("days", V.List (List.init (b - a) (fun i -> day (a + i))));
          ]
      in
      Ok
        (V.Map
           [
             ("weekdays", V.List (List.init 7 (fun i -> name wnames.((first_wd + i) mod 7))));
             ("months", V.List (List.init months month));
             ("weeks", V.List weeks);
             ("days", V.List (List.map (fun z -> day z) days));
           ])
  | _, s ->
      Error
        ( Printf.sprintf "calendar's start is %s; weeks start on monday or sunday."
            (Lfm_base.Text.quote s),
          "Write start=\"monday\" or start=\"sunday\"." )

let shape =
  let open Lfm_tmpl.Shape in
  let name = Map [ ("name", Str); ("short", Str) ] in
  let day =
    Map
      [
        ("id", Str);
        ("date", Str);
        ("day", Int);
        ("month", Int);
        ("year", Int);
        ("weekday", name);
        ("week", Str);
        ("in_range", Bool);
      ]
  in
  let week = Map [ ("id", Str); ("number", Int); ("year", Int); ("days", List day) ] in
  Map
    [
      ("weekdays", List name);
      ( "months",
        List
          (Map
             [
               ("id", Str);
               ("year", Int);
               ("number", Int);
               ("name", Str);
               ("short", Str);
               ("rows", List week);
               ("days", List day);
             ]) );
      ("weeks", List week);
      ("days", List day);
    ]

let%test "the stated shape is the shape of what it returns" =
  match make ~lang:"en" "2027" ~months:2 ~start:"monday" with
  | Ok v -> Lfm_tmpl.Shape.of_value v = shape
  | Error _ -> false

let%fixture cal ?(lang = "en") ?(start = "monday") first months =
  match make ~lang first ~months ~start with Ok (V.Map m) -> m | _ -> []

let%fixture field k = function V.Map m -> List.assoc k m | _ -> V.None_
let%fixture list = function V.List l -> l | _ -> []

let%test "a year has 12 months, 365 or 366 days, and every week has 7" =
  let c = cal "2028" 12 in
  List.length (list (List.assoc "months" c)) = 12
  && List.length (list (List.assoc "days" c)) = 366
  && List.for_all (fun w -> List.length (list (field "days" w)) = 7) (list (List.assoc "weeks" c))

let%test "ISO weeks: 2027-01-01 is a Friday in week 53 of 2026; Monday and Sunday weeks share ids" =
  let c = cal "2027-01" 1 in
  let d1 = List.hd (list (List.assoc "days" c)) in
  field "id" d1 = V.Str "d2027-01-01"
  && field "weekday" d1 = V.Map [ ("name", V.Str "Friday"); ("short", V.Str "Fri") ]
  && field "week" d1 = V.Str "w2026-53"
  && field "week" (List.hd (list (List.assoc "days" (cal ~start:"sunday" "2027-01" 1))))
     = V.Str "w2026-53"

let%test "a month grid starts on the week's first day and marks days of other months" =
  let m = List.hd (list (List.assoc "months" (cal ~lang:"de-DE" "2027-08" 1))) in
  let first_row = List.hd (list (field "rows" m)) in
  let d0 = List.hd (list (field "days" first_row)) in
  field "name" m = V.Str "August"
  && field "date" d0 = V.Str "2027-07-26"
  && field "in_range" d0 = V.Bool false
  && field "weekday" d0 = V.Map [ ("name", V.Str "Montag"); ("short", V.Str "Mo") ]

let%test "leap years and century rules hold: 2000-02-29 exists, 2100-02-29 does not" =
  days_of_civil 2000 3 1 - days_of_civil 2000 2 1 = 29
  && days_of_civil 2100 3 1 - days_of_civil 2100 2 1 = 28
  && List.for_all
       (fun z ->
         days_of_civil
           (let y, _, _ = civil_of_days z in
            y)
           (let _, m, _ = civil_of_days z in
            m)
           (let _, _, d = civil_of_days z in
            d)
         = z)
       (List.init 1000 (fun i -> (i * 97) - 30000))

let%test "bad arguments say what to write" =
  let err first months start =
    match make ~lang:"en" first ~months ~start with Error (w, _) -> w | Ok _ -> "ok"
  in
  err "27" 12 "monday" = "calendar's first is \"27\", not a year like 2027 or a month like 2027-08."
  && err "2027-13" 12 "monday" <> "ok"
  && err "2027" 40 "monday" = "calendar spans 40 months; it takes 1 to 36."
  && err "2027" 12 "friday" = "calendar's start is \"friday\"; weeks start on monday or sunday."
