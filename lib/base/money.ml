(* Minor units, exactly. ISO 4217 exponents (2024 list), with Stripe's charge units on top. *)
let exponents =
  [ (0, "BIF CLP DJF GNF ISK JPY KMF KRW PYG RWF UGX UYI VND VUV XAF XOF XPF");
    (3, "BHD IQD JOD KWD LYD OMR TND");
    (4, "CLF UYW");
    (2, "AED AFN ALL AMD ANG AOA ARS AUD AWG AZN BAM BBD BDT BGN BMD BND BOB BOV BRL BSD BTN BWP \
         BYN BZD CAD CDF CHE CHF CHW CNY COP COU CRC CUC CUP CVE CZK DKK DOP DZD EGP ERN ETB EUR \
         FJD FKP GBP GEL GHS GIP GMD GTQ GYD HKD HNL HTG HUF IDR ILS INR IRR JMD KES KGS KHR KPW \
         KYD KZT LAK LBP LKR LRD LSL MAD MDL MGA MKD MMK MNT MOP MRU MUR MVR MWK MXN MXV MYR MZN \
         NAD NGN NIO NOK NPR NZD PAB PEN PGK PHP PKR PLN QAR RON RSD RUB SAR SBD SCR SDG SEK SGD \
         SHP SLE SLL SOS SRD SSP STN SVC SYP SZL THB TJS TMT TOP TRY TTD TWD TZS UAH USD USN UYU \
         UZS VED VES WST XCD XCG YER ZAR ZMW ZWG ZWL") ]
[@@ocamlformat "disable"]

let table =
  let t = Hashtbl.create 200 in
  List.iter
    (fun (e, codes) ->
      List.iter
        (fun c -> if c <> "" then Hashtbl.replace t c (int_of_float (10. ** float e)))
        (String.split_on_char ' ' codes))
    exponents;
  (* Stripe's zero-decimal list (2026-10) has MGA; ISK and UGX are charged in hundredths. *)
  Hashtbl.replace t "MGA" 1;
  Hashtbl.replace t "ISK" 100;
  Hashtbl.replace t "UGX" 100;
  t

let scale code = Hashtbl.find_opt table (String.uppercase_ascii code)

(* Canonical decimal text: sign, integer digits without leading zeros, fraction without trailing
   zeros. *)
let canonical neg int frac =
  let strip_lead s =
    let i = ref 0 in
    while !i < String.length s - 1 && s.[!i] = '0' do
      incr i
    done;
    String.sub s !i (String.length s - !i)
  in
  let strip_trail s =
    let j = ref (String.length s) in
    while !j > 0 && s.[!j - 1] = '0' do
      decr j
    done;
    String.sub s 0 !j
  in
  let int = strip_lead (if int = "" then "0" else int) and frac = strip_trail frac in
  let body = if frac = "" then int else int ^ "." ^ frac in
  if neg && body <> "0" then "-" ^ body else body

let digits s = s <> "" && String.for_all (fun c -> c >= '0' && c <= '9') s

let decimal text =
  let n = String.length text in
  if n = 0 || n > 128 then None
  else
    let neg = text.[0] = '-' in
    let s = if text.[0] = '-' || text.[0] = '+' then String.sub text 1 (n - 1) else text in
    let mant, exp =
      match String.index_opt (String.lowercase_ascii s) 'e' with
      | Some k -> (String.sub s 0 k, Some (String.sub s (k + 1) (String.length s - k - 1)))
      | None -> (s, None)
    in
    let int, frac =
      match String.index_opt mant '.' with
      | Some k -> (String.sub mant 0 k, String.sub mant (k + 1) (String.length mant - k - 1))
      | None -> (mant, "")
    in
    if not (digits int && (frac = "" || digits frac) && not (String.contains mant '.' && frac = ""))
    then None
    else
      match exp with
      | None -> Some (canonical neg int frac)
      | Some e -> (
          let e' =
            if e <> "" && (e.[0] = '+' || e.[0] = '-') then String.sub e 1 (String.length e - 1)
            else e
          in
          match int_of_string_opt e with
          | Some x when digits e' && abs x <= 18 ->
              (* Shift the decimal point by x places. *)
              let all = int ^ frac and point = String.length int + x in
              if point <= 0 then Some (canonical neg "0" (String.make (-point) '0' ^ all))
              else if point >= String.length all then
                Some (canonical neg (all ^ String.make (point - String.length all) '0') "")
              else
                Some
                  (canonical neg (String.sub all 0 point)
                     (String.sub all point (String.length all - point)))
          | _ -> None)

let of_minor amount scale =
  let places = String.length (string_of_int scale) - 1 in
  let neg = amount < 0 in
  let a = string_of_int (abs amount) in
  let a =
    if String.length a <= places then String.make (places - String.length a + 1) '0' ^ a else a
  in
  let cut = String.length a - places in
  canonical neg (String.sub a 0 cut) (String.sub a cut places)

(* The sign applies to the whole amount: -1250 cents is -12.50, not -12.-50. *)
let decimal_of_minor amount scale =
  let places = String.length (string_of_int scale) - 1 in
  if places = 0 then string_of_int amount
  else
    let a = abs amount in
    Printf.sprintf "%s%d.%0*d" (if amount < 0 then "-" else "") (a / scale) places (a mod scale)

let show amount currency scale =
  let c = String.uppercase_ascii currency in
  match scale with
  | None -> Printf.sprintf "%d %s" amount c
  | Some s -> decimal_of_minor amount s ^ " " ^ c

let minor_of_written written scale =
  let cut =
    max
      (String.rindex_opt written '.' |> Option.value ~default:(-1))
      (String.rindex_opt written ',' |> Option.value ~default:(-1))
  in
  let whole, decimals =
    if cut >= 0 && String.length written - cut - 1 <= 2 then
      (String.sub written 0 cut, String.sub written (cut + 1) (String.length written - cut - 1))
    else (written, "")
  in
  let ds =
    String.concat ""
      (List.filter_map
         (fun c -> if c >= '0' && c <= '9' then Some (String.make 1 c) else None)
         (List.init (String.length whole) (String.get whole)))
  in
  match int_of_string_opt ds with
  | None -> None
  | Some major ->
      if decimals = "" then Some (major * scale)
      else if scale <> 100 then None
      else
        let d = if String.length decimals = 1 then decimals ^ "0" else decimals in
        Option.map (fun minor -> (major * scale) + minor) (int_of_string_opt d)

(* \d{1,3}([.,' nbsp narrow-nbsp]\d{3})+([.,]\d{1,2})? | \d+([.,]\d{1,2})? *)
let find_amounts t =
  let n = String.length t in
  let digit i = i < n && t.[i] >= '0' && t.[i] <= '9' in
  let run i =
    let j = ref i in
    while digit !j do
      incr j
    done;
    !j
  in
  (* A group separator and its byte length at i. *)
  let sep i =
    if i >= n then 0
    else
      match t.[i] with
      | '.' | ',' | '\'' | ' ' -> 1
      | '\xc2' when i + 1 < n && t.[i + 1] = '\xa0' -> 2
      | '\xe2' when i + 2 < n && t.[i + 1] = '\x80' && t.[i + 2] = '\xaf' -> 3
      | _ -> 0
  in
  let decimals j =
    if j < n && (t.[j] = '.' || t.[j] = ',') && digit (j + 1) then
      let e = run (j + 1) in
      if e - j - 1 <= 2 then e else j
    else j
  in
  let out = ref [] and i = ref 0 in
  while !i < n do
    if digit !i && (!i = 0 || not (digit (!i - 1))) then begin
      let e = run !i in
      (* Grouped thousands first. *)
      let grouped =
        if e - !i <= 3 then
          let rec go j last =
            let s = sep j in
            if s > 0 && run (j + s) - (j + s) = 3 && not (digit (j + s + 3)) then
              go (j + s + 3) (j + s + 3)
            else last
          in
          go e e
        else e
      in
      let stop = decimals grouped in
      out := (!i, stop) :: !out;
      i := max stop (!i + 1)
    end
    else incr i
  done;
  List.rev !out

let tokens code =
  let c = String.lowercase_ascii code in
  c
  ::
  (match String.uppercase_ascii code with
  | "EUR" -> [ "€"; "euro" ]
  | "USD" -> [ "$"; "us$" ]
  | "GBP" -> [ "£" ]
  | "CHF" -> [ "fr." ]
  | "JPY" -> [ "¥"; "円" ]
  | "SEK" | "NOK" | "DKK" -> [ "kr" ]
  | "PLN" -> [ "zł" ]
  | _ -> [])

let%test "decimals compare exactly; minor units become decimals" =
  decimal "12.50" = Some "12.5"
  && decimal "0012" = Some "12"
  && decimal "1.2e3" = Some "1200"
  && decimal "-0.0" = Some "0"
  && decimal "1,200" = None
  && decimal "12." = None
  && decimal "€12" = None
  && decimal "5e-2" = Some "0.05"
  && of_minor 1250 100 = "12.5"
  && of_minor 5 100 = "0.05"
  && of_minor 1200 1 = "1200"
  && of_minor 1234 1000 = "1.234"
  && scale "eur" = Some 100
  && scale "JPY" = Some 1
  && scale "KWD" = Some 1000
  && scale "MGA" = Some 1
  && scale "ISK" = Some 100
  && scale "XYZ" = None
  && show 1250 "eur" (Some 100) = "12.50 EUR"
  && show 990 "jpy" (Some 1) = "990 JPY"

let%test "negative amounts keep one sign in front" =
  decimal_of_minor (-1250) 100 = "-12.50"
  && decimal_of_minor (-50) 100 = "-0.50"
  && decimal_of_minor 50 100 = "0.50"
  && decimal_of_minor (-1234) 1000 = "-1.234"
  && decimal_of_minor (-7) 1 = "-7"
  && show (-1250) "eur" (Some 100) = "-12.50 EUR"
  && of_minor (-1250) 100 = "-12.5"

let%test "amounts as people write them" =
  minor_of_written "12,00" 100 = Some 1200
  && minor_of_written "1.200,50" 100 = Some 120050
  && minor_of_written "1,200.50" 100 = Some 120050
  && minor_of_written "1 200" 100 = Some 120000
  && minor_of_written "12" 1 = Some 12
  && List.map
       (fun (a, b) -> String.sub "ab 1.200,50 € or 49 $ and 3\xc2\xa0000" a (b - a))
       (find_amounts "ab 1.200,50 € or 49 $ and 3\xc2\xa0000")
     = [ "1.200,50"; "49"; "3\xc2\xa0000" ]
