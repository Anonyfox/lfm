(* The offers key, read once per page and checked as Go lfm's commercecheck checked it. *)
open Lfm_base
module C = Lfm_site.Config
module R = Lfm_check.Commerce_rules

let at (c : C.t) = C.location c.origin
let str (o : C.t) k = match C.get o [ k ] with Some { value = String s; _ } -> Some s | _ -> None
let control s = String.exists (fun c -> Char.code c < 32 || Char.code c = 127) s

let id_shape prefix v =
  match Text.drop_prefix ~prefix v with
  | Some rest ->
      rest <> ""
      && String.for_all
           (fun c -> (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'))
           rest
  | None -> false

let alnum s =
  s <> ""
  && String.for_all
       (fun c -> (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'))
       s

(* Stripe's custom_fields, as a Payment Link's snapshot. *)
let custom_fields path (v : C.t) report =
  let bad (where : C.t) m fix =
    report (Rule.report R.fields ~at:(at where) (path ^ ": " ^ m) ~fix)
  in
  match v.value with
  | Array fields ->
      if List.length fields > 3 then
        bad v "Stripe takes at most three custom fields."
          "Collect email, name and address with Stripe's own options; keep three fields at most.";
      let seen = Hashtbl.create 4 in
      List.iteri
        (fun k (f : C.t) ->
          let here = Printf.sprintf "[%d]" k in
          match f.value with
          | Object _ -> (
              (match C.get f [ "key" ] with
              | Some ({ value = String key; _ } as kv) ->
                  if (not (alnum key)) || String.length key > 200 || Hashtbl.mem seen key then
                    bad kv
                      (here ^ ".key repeats or is not letters and digits.")
                      "Give each field a distinct key of letters and digits, up to 200.";
                  Hashtbl.replace seen key ()
              | _ -> bad f (here ^ " has no key.") "Copy the field's key from Stripe.");
              (match C.get f [ "label" ] with
              | Some ({ value = Object _; _ } as l) -> (
                  (match C.get l [ "type" ] with
                  | Some { value = String "custom"; _ } -> ()
                  | _ ->
                      bad l
                        (here ^ ".label.type is not custom.")
                        "Stripe's labels are {\"type\": \"custom\", \"custom\": \"…\"}.");
                  match C.get l [ "custom" ] with
                  | Some { value = String t; _ } when String.trim t <> "" && Utf8.length t <= 100 ->
                      ()
                  | _ ->
                      bad l
                        (here ^ ".label.custom is not text of 1 to 100 characters.")
                        "Write the question buyers see, up to 100 characters.")
              | _ ->
                  bad f (here ^ " has no label.") "Add {\"type\": \"custom\", \"custom\": \"…\"}.");
              match C.get f [ "type" ] with
              | Some { value = String ("text" | "numeric"); _ } ->
                  let opt =
                    match C.get f [ "text" ] with Some x -> Some x | None -> C.get f [ "numeric" ]
                  in
                  Option.iter
                    (fun (o : C.t) ->
                      let len k =
                        match C.get o [ k ] with Some { value = Int n; _ } -> Some n | _ -> None
                      in
                      match (len "minimumLength", len "maximumLength") with
                      | lo, hi
                        when (match lo with Some n -> n < 0 || n > 255 | None -> false)
                             || match hi with Some n -> n < 1 || n > 255 | None -> false ->
                          bad o
                            (here ^ " has lengths outside 0 to 255.")
                            "Keep minimumLength and maximumLength between 0 and 255."
                      | Some lo, Some hi when lo > hi ->
                          bad o (here ^ " has a minimum above its maximum.") "Swap them."
                      | _ -> ())
                    opt
              | Some { value = String "dropdown"; _ } -> (
                  match C.get f [ "dropdown"; "options" ] with
                  | Some ({ value = Array opts; _ } as o) ->
                      let values =
                        List.filter_map
                          (fun (x : C.t) ->
                            Option.bind (C.get x [ "value" ]) (fun (v : C.t) ->
                                match v.value with String s -> Some s | _ -> None))
                          opts
                      in
                      if
                        opts = []
                        || List.length opts > 200
                        || List.length (List.sort_uniq compare values) <> List.length opts
                      then
                        bad o
                          (here ^ " needs 1 to 200 dropdown options with distinct values.")
                          "Give each option its own value and label."
                  | _ -> bad f (here ^ " is a dropdown without options.") "Add dropdown.options.")
              | Some t ->
                  bad t
                    (here ^ ".type is not text, numeric or dropdown.")
                    "Use one of Stripe's three field types."
              | None -> bad f (here ^ " has no type.") "Set type to text, numeric or dropdown.")
          | _ -> bad f (here ^ " is not an object.") "Copy the field object from Stripe.")
        fields
  | _ ->
      bad v "customFields is not an array."
        "Copy the Payment Link's custom_fields array, or omit it."

let read (cfg : C.t) =
  let findings = ref [] in
  let report d = findings := d :: !findings in
  let offers =
    match C.get cfg [ "offers" ] with
    | Some { value = Object members; _ } ->
        let skus = Hashtbl.create 8 and checkouts = Hashtbl.create 8 in
        List.map
          (fun (key, (m : C.member)) ->
            let o = m.v in
            let path = "offers." ^ key in
            List.iter
              (fun k ->
                if C.get o [ k ] = None then
                  report
                    (Rule.report R.config ~at:(at o)
                       (Printf.sprintf "The offer %s has no %s." key k)
                       ~fix:(Printf.sprintf "Add %s.%s: the checks match the offer by it." path k)))
              [ "sku"; "name"; "checkout" ];
            let sku = str o "sku" in
            Option.iter
              (fun s ->
                let where = at (Option.get (C.get o [ "sku" ])) in
                if control s then
                  report
                    (Rule.report R.config ~at:where
                       (path ^ ".sku holds control characters.")
                       ~fix:"Use a printable identifier.");
                match Hashtbl.find_opt skus s with
                | Some other ->
                    report
                      (Rule.report R.sku ~at:where
                         (Printf.sprintf "The offers %s and %s share the sku %s." other key
                            (Text.quote s))
                         ~fix:
                           "Give each sellable unit its own sku; make bundles and variants offers \
                            of their own.")
                | None -> Hashtbl.replace skus s key)
              sku;
            let checkout = str o "checkout" in
            Option.iter
              (fun url ->
                let where = at (Option.get (C.get o [ "checkout" ])) in
                List.iter
                  (fun (f : Lfm_check.Checkout.finding) ->
                    report
                      (Rule.report
                         (if f.error then R.checkout else R.payment_link)
                         ~at:where
                         (path ^ ".checkout: " ^ f.message)
                         ~fix:f.fix))
                  (Lfm_check.Checkout.check url);
                match Lfm_check.Checkout.identity url with
                | Some id -> (
                    match Hashtbl.find_opt checkouts id with
                    | Some (other, other_sku) when other_sku <> sku ->
                        report
                          (Rule.report R.config ~at:where
                             (Printf.sprintf "The offers %s and %s share one checkout link." other
                                key)
                             ~fix:
                               "Give each offer the Payment Link of its own Stripe Price; query \
                                parameters do not select another price.")
                    | Some _ -> ()
                    | None -> Hashtbl.replace checkouts id (key, sku))
                | None -> ())
              checkout;
            let price =
              match C.get o [ "price" ] with
              | None -> None
              | Some p -> (
                  match (C.get p [ "amountMinor" ], C.get p [ "currency" ]) with
                  | Some ({ value = Int a; _ } as av), Some ({ value = String cur; _ } as cv) ->
                      let code = String.uppercase_ascii cur in
                      if
                        String.length code <> 3
                        || not (String.for_all (fun c -> c >= 'A' && c <= 'Z') code)
                      then begin
                        report
                          (Rule.report R.price ~at:(at cv)
                             (path ^ ".price.currency is not a three-letter code.")
                             ~fix:"Write the Stripe Price's currency, such as EUR or JPY.");
                        None
                      end
                      else begin
                        (match Money.scale code with
                        | None ->
                            report
                              (Rule.report R.price_unchecked ~at:(at cv)
                                 (Printf.sprintf
                                    "%s.price.currency %s is not a currency whose minor units lfm \
                                     knows."
                                    path code)
                                 ~fix:
                                   "Check the code against Stripe's currencies; price agreement is \
                                    skipped for it.")
                        | Some _ -> ());
                        if (code = "ISK" || code = "UGX") && a mod 100 <> 0 then
                          report
                            (Rule.report R.price ~at:(at av)
                               (Printf.sprintf
                                  "%s.price.amountMinor must be divisible by 100 for %s." path code)
                               ~fix:
                                 "Stripe charges these in hundredths of the whole unit: copy the \
                                  Price's amount.");
                        (match checkout with
                        | Some u
                          when match Href.parse u with
                               | Ok h -> (
                                   Lfm_check.Checkout.stripe_host (Href.host_string h)
                                   &&
                                   match h.query with
                                   | Some q -> Text.contains q "prefilled_amount"
                                   | None -> false)
                               | Error _ -> false ->
                            report
                              (Rule.report R.payment_link ~at:(at o)
                                 (Printf.sprintf
                                    "The offer %s has a fixed price, but its checkout prefills an \
                                     amount."
                                    key)
                                 ~fix:
                                   "prefilled_amount is for amounts the customer chooses: use the \
                                    fixed Price's Payment Link.")
                        | _ -> ());
                        Some (a, code)
                      end
                  | _ ->
                      report
                        (Rule.report R.price_unchecked ~at:(at p)
                           (path ^ ".price needs both amountMinor and currency.")
                           ~fix:
                             "Declare both for a fixed price, or omit price for a quote or a price \
                              the buyer chooses.");
                      None)
            in
            (match C.get o [ "stripe" ] with
            | Some st ->
                List.iter
                  (fun (k, prefix) ->
                    match C.get st [ k ] with
                    | Some ({ value = String v; _ } as sv) when not (id_shape prefix v) ->
                        report
                          (Rule.report R.config ~at:(at sv)
                             (Printf.sprintf "%s.stripe.%s is not a %s… ID." path k prefix)
                             ~fix:
                               "Copy the ID from Stripe; a Product, a Price, a Payment Link and \
                                its URL are four different values.")
                    | _ -> ())
                  [ ("productId", "prod_"); ("priceId", "price_"); ("paymentLinkId", "plink_") ];
                Option.iter
                  (fun cf -> custom_fields (path ^ ".stripe.customFields") cf report)
                  (C.get st [ "customFields" ])
            | None -> ());
            {
              Lfm_check.Page.key;
              sku = Option.value ~default:key sku;
              name = Option.value ~default:"" (str o "name");
              checkout;
              price;
            })
          members
    | _ -> []
  in
  (offers, List.rev !findings)

(* ── Tests ── *)

let%fixture cfg s = match C.parse ~file:"lfm.json" s with Ok c -> c | Error _ -> failwith "parse"

let%fixture msgs s =
  List.map (fun (d : Diagnostic.t) -> (Rule_id.to_string d.rule, d.message)) (snd (read (cfg s)))

let%test "offers: identity, prices, links and Stripe IDs" =
  let ok =
    {|{"offers":{"kit":{"sku":"kit","name":"Kit","checkout":"https://buy.stripe.com/aB1","price":{"amountMinor":1290,"currency":"eur"},"stripe":{"priceId":"price_1Ab"}}}}|}
  in
  msgs ok = []
  && (match read (cfg ok) with [ o ], _ -> o.price = Some (1290, "EUR") | _ -> false)
  && List.mem
       ("commerce.sku", "The offers a and b share the sku \"x\".")
       (msgs
          {|{"offers":{"a":{"sku":"x","name":"A","checkout":"https://buy.stripe.com/a1"},"b":{"sku":"x","name":"B","checkout":"https://buy.stripe.com/b1"}}}|})
  && List.mem
       ("commerce.config", "The offers a and b share one checkout link.")
       (msgs
          {|{"offers":{"a":{"sku":"x","name":"A","checkout":"https://buy.stripe.com/a1"},"b":{"sku":"y","name":"B","checkout":"https://buy.stripe.com/a1?utm_source=b"}}}|})
  && List.exists
       (fun (r, _) -> r = "commerce.price")
       (msgs
          {|{"offers":{"a":{"sku":"a","name":"A","checkout":"https://buy.stripe.com/a1","price":{"amountMinor":150,"currency":"ISK"}}}}|})
  && List.exists
       (fun (r, m) -> r = "commerce.payment-link" && Text.contains m "test-mode")
       (msgs {|{"offers":{"a":{"sku":"a","name":"A","checkout":"https://buy.stripe.com/test_a1"}}}|})
  && List.exists
       (fun (r, _) -> r = "commerce.fields")
       (msgs
          {|{"offers":{"a":{"sku":"a","name":"A","checkout":"https://buy.stripe.com/a1","stripe":{"customFields":[{"key":"x y","label":{"type":"custom","custom":"Q"},"type":"text"}]}}}}|})
  && List.exists
       (fun (r, m) -> r = "commerce.config" && Text.contains m "has no name")
       (msgs {|{"offers":{"a":{"sku":"a","checkout":"https://buy.stripe.com/a1"}}}|})
