(* Ported from Go lfm's commercecheck.Checkout, with the same parameter rules (Stripe docs,
   checked 2026-10-16). *)
open Lfm_base

let stripe_host h =
  match String.lowercase_ascii h with
  | "buy.stripe.com" | "book.stripe.com" | "donate.stripe.com" | "checkout.stripe.com" -> true
  | _ -> false

let parse s = Result.to_option (Href.parse (String.trim s))

let identity s =
  match parse s with
  | Some u when u.scheme = "https" && u.host <> None && u.username = "" && u.password = "" ->
      let h = Href.href u in
      let cut =
        List.fold_left
          (fun acc c -> match String.index_opt h c with Some k -> min acc k | None -> acc)
          (String.length h) [ '?'; '#' ]
      in
      Some (String.sub h 0 cut)
  | _ -> None

let word c = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')

let placeholder raw =
  Text.contains raw "{{" || Text.contains raw "}}" || Text.contains raw "${"
  ||
  match parse raw with
  | None -> false
  | Some u ->
      let host = Href.host_string u in
      host = "example.com" || host = "example.org"
      || String.ends_with ~suffix:".example.com" host
      || String.ends_with ~suffix:".example.org" host
      ||
      let s =
        String.lowercase_ascii
          (host ^ u.path ^ "?" ^ Option.value ~default:"" u.query ^ "#"
          ^ Option.value ~default:"" u.fragment)
      in
      List.exists
        (fun t ->
          let rec from k =
            match Text.find ~from:k s t with
            | None -> false
            | Some j ->
                let e = j + String.length t in
                (j = 0 || not (word s.[j - 1]))
                && (t = "your_" || e >= String.length s || not (word s.[e]))
                || from (j + 1)
          in
          from 0)
        [ "replace"; "todo"; "xxx"; "placeholder"; "changeme"; "your_" ]

type finding = { error : bool; message : string; fix : string }

let alnum s =
  s <> ""
  && String.for_all
       (fun c -> (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'))
       s

let tracking s =
  s <> ""
  && String.for_all
       (fun c ->
         (c >= 'a' && c <= 'z')
         || (c >= 'A' && c <= 'Z')
         || (c >= '0' && c <= '9')
         || c = '_' || c = '-')
       s

let plain_email s =
  match String.index_opt s '@' with
  | Some k when k > 0 && k < String.length s - 1 ->
      let local = String.sub s 0 k and domain = String.sub s (k + 1) (String.length s - k - 1) in
      (not (String.contains domain '@'))
      && String.contains domain '.'
      && String.for_all
           (fun c ->
             c > ' ' && c <> '<' && c <> '>' && c <> '"' && c <> ',' && c <> '(' && c <> ')')
           (local ^ domain)
  | _ -> false

(* A query parameter's name, printed only when it is short and harmless. *)
let safe_name n =
  if
    String.length n < 40
    && n <> ""
    && String.for_all
         (fun c ->
           (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_')
         n
    && not (Char.code n.[0] >= 48 && Char.code n.[0] <= 57)
  then n
  else "(a nonstandard name)"

let pct_decode s =
  let b = Buffer.create (String.length s) and n = String.length s in
  let hex c =
    match c with
    | '0' .. '9' -> Some (Char.code c - 48)
    | 'a' .. 'f' -> Some (Char.code c - 87)
    | 'A' .. 'F' -> Some (Char.code c - 55)
    | _ -> None
  in
  let rec go i =
    if i >= n then Some (Buffer.contents b)
    else if s.[i] = '+' then (
      Buffer.add_char b ' ';
      go (i + 1))
    else if s.[i] = '%' then
      if i + 2 < n then
        match (hex s.[i + 1], hex s.[i + 2]) with
        | Some x, Some y ->
            Buffer.add_char b (Char.chr ((x * 16) + y));
            go (i + 3)
        | _ -> None
      else None
    else (
      Buffer.add_char b s.[i];
      go (i + 1))
  in
  go 0

let check raw =
  let issues = ref [] in
  let add error message fix = issues := { error; message; fix } :: !issues in
  let raw_t = raw in
  match parse raw_t with
  | Some u
    when u.scheme = "https" && u.host <> None && u.username = "" && u.password = ""
         && not
              (String.exists
                 (fun c -> c = '\r' || c = '\n' || c = '\t' || c = ' ' || c = '\\')
                 raw_t) ->
      let host = Href.host_string u in
      if placeholder raw_t then
        [
          {
            error = true;
            message = "The checkout link is a placeholder.";
            fix = "Paste the real Payment Link URL from Stripe into the offer's checkout.";
          };
        ]
      else begin
        let without_fragment = Href.href (Href.without_fragment u) in
        if not (Web.public without_fragment) then
          add true "The checkout link is not a public address buyers can reach."
            "Use the public Stripe or custom checkout host; local and private addresses serve no \
             buyer.";
        if host = "api.stripe.com" || host = "dashboard.stripe.com" then
          add true "The checkout link is a Stripe API or Dashboard URL, which buyers cannot open."
            "Use the Payment Link's public url from Stripe.";
        if u.fragment <> None then
          add false "The checkout link has a #fragment."
            "Drop it unless the checkout page needs it: fragments never reach Stripe and prefill \
             nothing.";
        if stripe_host host then
          begin if host = "checkout.stripe.com" then
            add false "The checkout link is a Checkout Session URL, which expires."
              "Use a Payment Link, which stays valid; keep a Session URL only if something renews \
               it."
          else begin
            let segs = String.split_on_char '/' u.path in
            (match segs with
            | [ ""; seg ]
              when alnum
                     (match Text.drop_prefix ~prefix:"test_" seg with Some r -> r | None -> seg) ->
                ()
            | _ ->
                add false "The Payment Link's path does not look like Stripe's."
                  "Copy its exact url from Stripe; prod_, price_ and plink_ IDs do not go in the \
                   path.");
            if String.starts_with ~prefix:"/test_" u.path then
              add false "The checkout link is a Stripe test-mode Payment Link."
                "Replace it with the live Payment Link before selling.";
            let pairs =
              match u.query with
              | None | Some "" -> Some []
              | Some q ->
                  List.fold_left
                    (fun acc part ->
                      Option.bind acc (fun l ->
                          if part = "" then Some l
                          else
                            let k, v =
                              match String.index_opt part '=' with
                              | Some i ->
                                  ( String.sub part 0 i,
                                    String.sub part (i + 1) (String.length part - i - 1) )
                              | None -> (part, "")
                            in
                            match (pct_decode k, pct_decode v) with
                            | Some k, Some v -> Some ((k, v) :: l)
                            | _ -> None))
                    (Some []) (String.split_on_char '&' q)
                  |> Option.map List.rev
            in
            match pairs with
            | None ->
                add true "The checkout link's query cannot be read unambiguously."
                  "Build the parameters with URLSearchParams; fix the broken percent escapes."
            | Some pairs ->
                let names = List.sort_uniq compare (List.map fst pairs) in
                List.iter
                  (fun name ->
                    match
                      List.filter_map (fun (k, v) -> if k = name then Some v else None) pairs
                    with
                    | [ value ] -> (
                        match name with
                        | "client_reference_id" | "utm_source" | "utm_medium" | "utm_campaign"
                        | "utm_term" | "utm_content" ->
                            let limit = if name = "client_reference_id" then 200 else 150 in
                            if String.length value > limit || not (tracking value) then
                              add false
                                (Printf.sprintf "Stripe may drop the checkout link's %s." name)
                                (Printf.sprintf
                                   "Use only letters, digits, _ and -, at most %d characters." limit)
                        | "prefilled_email" | "locked_prefilled_email" ->
                            if not (plain_email value) then
                              add false
                                "The checkout link prefills something that is not a plain email \
                                 address."
                                "Use the address alone, without a display name."
                        | "prefilled_promo_code" ->
                            if not (alnum value) then
                              add false
                                "The checkout link's promotion code is not letters and digits."
                                "Use a valid Stripe promotion code, and allow promotion codes on \
                                 the Payment Link."
                        | "prefilled_amount" ->
                            if
                              not
                                (value <> "" && String.for_all (fun c -> c >= '0' && c <= '9') value)
                            then
                              add false
                                "The checkout link's prefilled_amount is not a whole number of \
                                 minor units."
                                "Write cents as an integer; it applies only to amounts the \
                                 customer chooses."
                        | "locale" ->
                            if
                              value <> "auto"
                              && (String.contains value '_' || not (Lang_tag.well_formed value))
                            then
                              add false "The checkout link's locale is not a language tag."
                                "Use a Stripe Checkout locale such as de or auto, or omit it."
                        | _ ->
                            add false
                              (Printf.sprintf
                                 "The checkout link's parameter %s is not one Payment Links read."
                                 (safe_name name))
                              "Remove it; answers and quiz state reach Stripe through its custom \
                               fields, not invented parameters.")
                    | _ ->
                        add false
                          (Printf.sprintf "The checkout link repeats its parameter %s."
                             (safe_name name))
                          "Keep one value: which one Stripe reads is not defined.")
                  names;
                if
                  List.mem_assoc "prefilled_email" pairs
                  && List.mem_assoc "locked_prefilled_email" pairs
                then
                  add false "The checkout link prefills the email twice, editable and locked."
                    "Keep the one you mean; the locked one wins."
          end
          end;
        List.rev !issues
      end
  | _ ->
      [
        {
          error = true;
          message = "The checkout link is not an absolute https URL without credentials or spaces.";
          fix =
            "Use the hosted Stripe URL itself; a product, price or Payment Link ID is not a URL.";
        };
      ]

let%test "checkout links: hosts, paths, modes and parameters" =
  let msgs u = List.map (fun f -> f.message) (check u) in
  msgs "https://buy.stripe.com/aB12cD" = []
  && msgs "https://buy.stripe.com/test_aB12?prefilled_promo_code=SAVE10&locale=de"
     = [ "The checkout link is a Stripe test-mode Payment Link." ]
  && List.length (msgs "https://buy.stripe.com/aB12?utm_source=a%20b&foo=1&locale=de_DE") = 3
  && msgs "https://checkout.stripe.com/c/pay/cs_x"
     = [ "The checkout link is a Checkout Session URL, which expires." ]
  && check "http://buy.stripe.com/x" |> List.exists (fun f -> f.error)
  && msgs "https://buy.example.com/x" = [ "The checkout link is a placeholder." ]
  && check "https://dashboard.stripe.com/payment-links/plink_1" |> List.exists (fun f -> f.error)
  && msgs "https://pay.acme.dev/x?anything=1" = []
  && identity "https://BUY.stripe.com/aB12?x=1#y" = Some "https://buy.stripe.com/aB12"
  && identity "http://buy.stripe.com/a" = None
