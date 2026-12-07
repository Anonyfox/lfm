(* The commerce family: secret keys that must never ship, the legal links a page that sells needs,
   checkout links, and offers that agree across the config, the visible page and its JSON-LD. *)
open Lfm_base

let secrets =
  Rule.define "commerce.secrets"
    "No Stripe secret, restricted or webhook key in config or in what ships."
    ~help:
      "Errors when a value shaped like a Stripe sk_, rk_ or whsec_ key appears in lfm.json, in a \
       page, or in a shipped JS, CSS, JSON, SVG or text file; the report never prints the value. \
       Anyone can read a published key and charge, refund or read the account. Remove it, keep it \
       on a server, and roll the key in Stripe; public pk_ keys and object IDs are fine."

let legal =
  Rule.define "commerce.legal" ~severity:Severity.Warning
    "A page that sells links the owner's privacy policy, and a German one an Impressum."
    ~help:
      "Warns when a page with declared offers or a Stripe checkout link has no visible link to a \
       privacy policy (privacy, Datenschutz…), and, on a German page, none to an Impressum. \
       Selling without them is unlawful in the EU and Germany and makes a careful buyer stop. Link \
       the owner's pages, typically in the footer; legal text comes from the owner, never from the \
       page's author."

let checkout =
  Rule.define "commerce.checkout" "Checkout links are public https addresses buyers can open."
    ~help:
      "Errors for a checkout link that is not an absolute public https URL, holds credentials or \
       spaces, is a placeholder, is a Stripe API or Dashboard URL, or has a query Stripe cannot \
       read. Buyers who click it cannot pay. Paste the live Payment Link's url from Stripe into \
       the offer's checkout."

let payment_link =
  Rule.define "commerce.payment-link" ~severity:Severity.Warning
    "Payment Links are live, lasting and carry only what Stripe reads."
    ~help:
      "Warns for test-mode Payment Links, Checkout Session URLs (they expire), unexpected Payment \
       Link paths, #fragments, query parameters Stripe drops, rejects or does not read, repeated \
       parameters, an amount prefill on a fixed price, and checkout used as a form target or \
       download. Each can charge in test mode, break later, or lose what the link was meant to \
       carry. Use the live Payment Link with documented parameters, linked by a plain <a href>."

let discovery =
  Rule.define "commerce.discovery" ~severity:Severity.Warning
    "Each offer shows its checkout link, its price and its Schema.org Offer."
    ~help:
      "Warns when an offer's checkout link is never a usable <a href> on the page as it loads \
       (missing, hidden, inert, in a template or aria-disabled), when a fixed price is not written \
       with its currency in the visible text, and when a fixed-price offer has no Offer in the \
       JSON-LD. Buyers need a direct path to pay, and search engines and assistants need the price \
       in the page. Link the checkout, write the price, and describe the offer in jsonld with the \
       same sku."

let structured_data =
  Rule.define "commerce.structured-data" "JSON-LD prices are what checkout charges."
    ~help:
      "Errors for a negative Offer price, an Offer price that differs from its offer's amountMinor \
       in the same currency, and a BuyAction target that is not a public https address. A search \
       result showing one price while checkout charges another costs trust and breaks merchant \
       policies. Derive price and target in jsonld from the offer's config: \"{{ \
       page.offers.kit.checkout }}\"."

let offer_data =
  Rule.define "commerce.offer-data" ~severity:Severity.Warning
    "JSON-LD Offers state one price with its currency; BuyActions point at checkout."
    ~help:
      "Warns for an Offer price that is not one machine-readable decimal, an empty or different \
       priceCurrency, a fixed-price offer's Offer without price or currency, an Offer with only \
       one of the two, and a BuyAction without a target or with another target than its offer's \
       checkout. Incomplete facts make search engines skip the offer or show it wrong. Write both \
       from the offer's config."

let config =
  Rule.define "commerce.config" ~severity:Severity.Warning
    "Each offer has a sku, a name and a checkout link of its own."
    ~help:
      "Warns for an offer without sku, name or checkout, a sku with control characters, Stripe IDs \
       without their prefix (prod_, price_, plink_), and two offers sharing one checkout link. \
       Without them the checks cannot match the offer, and a shared link sends buyers to one \
       product for two offers. Give each offer its own sku and Payment Link, and copy IDs exactly \
       from Stripe."

let sku =
  Rule.define "commerce.sku" "No two offers share a sku."
    ~help:
      "Errors when two offers of a page declare the same sku. The sku is how structured data, \
       checkout and reports tell offers apart; sharing it attaches one offer's price to the other. \
       Give each sellable unit its own sku, and make bundles and variants offers of their own."

let price =
  Rule.define "commerce.price" "Offer prices are whole minor units in a currency code."
    ~help:
      "Errors when price.currency is not a three-letter code, and when ISK or UGX amounts are not \
       divisible by 100 (Stripe charges them in hundredths). amountMinor is what Stripe charges: \
       1290 for 12.90 EUR, 1290 for 1290 JPY; a wrong one publishes a price checkout does not \
       charge. Copy it from the Stripe Price."

let price_unchecked =
  Rule.define "commerce.price-unchecked" ~severity:Severity.Warning
    "Offer prices can be checked: both halves, in a currency lfm knows."
    ~help:
      "Warns when an offer's price lacks amountMinor or currency, or names a currency whose minor \
       units lfm does not know. lfm then cannot compare the price with the page's text and \
       structured data. Declare both, from the Stripe Price, or omit price for a quote."

let fields =
  Rule.define "commerce.fields" "An offer's Stripe custom fields stay within what Stripe accepts."
    ~help:
      "Errors for an offer's stripe.customFields that Stripe rejects: more than three fields, keys \
       that repeat or are not letters and digits, labels that are not custom text up to 100 \
       characters, types other than text, numeric or dropdown, lengths outside 0 to 255, and \
       dropdowns without 1 to 200 distinct options. A field Stripe rejects breaks the Payment Link \
       or asks buyers the wrong question. Copy the Payment Link's custom_fields, or omit them."

let rules =
  [
    secrets;
    legal;
    checkout;
    payment_link;
    discovery;
    structured_data;
    offer_data;
    config;
    sku;
    price;
    price_unchecked;
    fields;
  ]

(* ── commerce.secrets ── *)

let prefixes = [ "sk_live_"; "sk_test_"; "rk_live_"; "rk_test_"; "whsec_" ]
let alnum c = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')

(* Where the first secret-shaped value starts: a prefix followed by at least 16 letters and digits.
   A prefix inside a short candidate is tried again ("sk_live_sk_live_…"). *)
let secret_at s =
  let n = String.length s in
  List.fold_left
    (fun first prefix ->
      let m = String.length prefix in
      let rec from at =
        match Text.find ~from:at s prefix with
        | None -> first
        | Some k ->
            let e = ref (k + m) in
            while !e < n && alnum s.[!e] do
              incr e
            done;
            if !e - k - m >= 16 then match first with Some f when f <= k -> first | _ -> Some k
            else from (k + 1)
      in
      from 0)
    None prefixes

let secret_message = "A Stripe secret-key-shaped value is published here (not printed)."

let secret_fix =
  "Remove it from the page, its config and bundled code; keep it on a server and roll the key in \
   Stripe."

(* ── commerce.legal ── *)

let stripe_checkout href =
  match Href.parse href with
  | Ok u -> (
      match Href.host_string u with "buy.stripe.com" | "checkout.stripe.com" -> true | _ -> false)
  | Error _ -> false

let contains_any s words = List.exists (Text.contains s) words

let legal_check =
  Check.elements "commerce.legal" [ legal ] ~tags:[ "a"; "html" ] (fun c ->
      let d = Ctx.dom c in
      let sells = ref ((Ctx.page c).offers <> []) in
      let privacy = ref false and imprint = ref false and lang = ref "" and links = ref [] in
      let visit i =
        if Dom.name d i = "html" then (
          if !lang = "" then
            lang := String.lowercase_ascii (Option.value ~default:"" (Dom.attr d i "lang")))
        else if not (Dom.in_template d i) then
          match Dom.attr d i "href" with
          | None -> ()
          | Some href ->
              if Text.contains (String.lowercase_ascii href) "stripe.com" && stripe_checkout href
              then sells := true;
              links := (i, href) :: !links
      in
      let finish () =
        (* Names are computed only for a page that sells. *)
        if !sells then
          List.iter
            (fun (i, href) ->
              if not (A11y.unexposed d i) then begin
                let about = String.lowercase_ascii (A11y.control_name c i ^ " " ^ href) in
                if contains_any about [ "datenschutz"; "privacy"; "privacidad"; "confidentialit" ]
                then privacy := true;
                if contains_any about [ "impressum"; "imprint"; "legal notice"; "mentions légales" ]
                then imprint := true
              end)
            !links;
        if !sells then begin
          if not !privacy then
            Ctx.report c legal "The page sells but links no privacy policy."
              ~fix:
                "Link the owner's privacy policy, a footer link is enough; never write legal text \
                 yourself.";
          if String.starts_with ~prefix:"de" !lang && not !imprint then
            Ctx.report c legal "A German page that sells links no Impressum."
              ~fix:
                "Link the owner's Impressum; for digital goods also the Widerrufsbelehrung. Never \
                 write legal text yourself."
        end
      in
      { visit; finish })

(* ── Checkout links on the page ── *)

let checkout_check =
  Check.page "commerce.checkout" [ checkout; payment_link; discovery; structured_data; offer_data ]
    (fun c ->
      let d = Ctx.dom c in
      let offers = (Ctx.page c).offers in
      let by_identity = Hashtbl.create 4 in
      List.iter
        (fun (o : Page.offer) ->
          Option.iter
            (fun id -> Hashtbl.add by_identity id o)
            (Option.bind o.checkout Checkout.identity))
        offers;
      (* The offers' own links were checked as config. *)
      let checked = Hashtbl.create 4 in
      List.iter
        (fun (o : Page.offer) -> Option.iter (fun u -> Hashtbl.replace checked u ()) o.checkout)
        offers;
      let usable = Hashtbl.create 4 in
      let inspect el raw =
        let raw = String.trim raw in
        (* Only Stripe's hosts and the offers' own links are checkout links: most links are
           neither, and are not parsed at all. *)
        if offers <> [] || Text.contains (String.lowercase_ascii raw) "stripe.com" then begin
          let id = Checkout.identity raw in
          let host = match Href.parse raw with Ok u -> Href.host_string u | Error _ -> "" in
          let known = Checkout.stripe_host host in
          let ours = match id with Some id -> Hashtbl.find_all by_identity id | None -> [] in
          if known || ours <> [] then begin
            if not (Hashtbl.mem checked raw) then begin
              Hashtbl.replace checked raw ();
              List.iter
                (fun (f : Checkout.finding) ->
                  Ctx.report c (if f.error then checkout else payment_link) ~el f.message ~fix:f.fix)
                (Checkout.check raw);
              if
                known
                && Text.contains raw "prefilled_amount="
                && List.exists (fun (o : Page.offer) -> o.price <> None) ours
              then
                Ctx.report c payment_link ~el
                  "This link prefills an amount, but its offer has a fixed price."
                  ~fix:
                    "Link the fixed Price's Payment Link; prefilled_amount is for amounts the \
                     buyer chooses."
            end;
            if el >= 0 && not (Dom.foreign d el) then
              match Dom.name d el with
              | "a" | "area" ->
                  if
                    (not (Dom.inactive d el))
                    && (not (Dom.hidden d el))
                    && not
                         (Text.equal_ci
                            (Option.value ~default:"" (Dom.attr d el "aria-disabled"))
                            "true")
                  then Option.iter (fun id -> Hashtbl.replace usable id ()) id;
                  if Dom.has d el "download" then
                    Ctx.report c payment_link ~el "The checkout link asks to download the page."
                      ~fix:"Remove download: buyers navigate to checkout."
              | "form" | "button" | "input" ->
                  Ctx.report c payment_link ~el "A Payment Link is used as a form's target."
                    ~fix:
                      "Link it with a plain <a href>; form data does not prefill Stripe's fields."
              | _ -> ()
          end
        end
      in
      for i = 0 to Dom.length d - 1 do
        if (not (Dom.foreign d i)) && not (Dom.in_template d i) then
          match Dom.name d i with
          | "a" | "area" -> Option.iter (inspect i) (Dom.attr d i "href")
          | "form" -> Option.iter (inspect i) (Dom.attr d i "action")
          | "button" | "input" -> Option.iter (inspect i) (Dom.attr d i "formaction")
          | _ -> ()
      done;
      (* ── Structured data: Offers and BuyActions against the declared offers ── *)
      let blocks = Jsonld_rules.expanded c in
      let verified = blocks = [] || List.exists (fun (_, _, ok) -> ok) blocks in
      let matched = Hashtbl.create 4 in
      let text_of v = Option.bind (List.nth_opt v 0) Ld.text in
      let targets node =
        List.concat_map
          (fun t ->
            match Ld.values t "urlTemplate" with
            | [] -> Option.to_list (Ld.text t)
            | l -> List.filter_map Ld.text l)
          (Ld.values node "target")
      in
      let find_offer ~sku node =
        match sku with
        | Some s -> List.find_opt (fun (o : Page.offer) -> o.sku = s) offers
        | None -> (
            let hits =
              List.filter_map
                (fun t ->
                  Option.bind (Checkout.identity t) (fun id ->
                      match Hashtbl.find_all by_identity id with [ o ] -> Some o | _ -> None))
                (targets node @ Option.to_list (text_of (Ld.values node "url")))
            in
            match List.sort_uniq compare (List.map (fun (o : Page.offer) -> o.key) hits) with
            | [ _ ] -> Some (List.hd hits)
            | _ -> None)
      in
      List.iter
        (fun (el, nodes, _) ->
          (* Every node, with the sku it stands for: its own, or its parent's through offers,
             potentialAction or itemOffered. *)
          let by_id = Hashtbl.create 8 in
          let rec collect inherited potential acc (v : Json.t) =
            match v with
            | `List l -> List.fold_left (collect inherited potential) acc l
            | `Assoc m when not (List.mem_assoc "@value" m) ->
                let own = text_of (Ld.values v "sku") in
                let sku = match own with Some _ -> own | None -> inherited in
                Option.iter
                  (fun id -> if List.length m > 1 then Hashtbl.add by_id id (sku, potential))
                  (Ld.id v);
                let acc = (v, sku, potential) :: acc in
                List.fold_left
                  (fun acc (k, child) ->
                    let passes =
                      List.exists
                        (fun n ->
                          List.mem k [ "http://schema.org/" ^ n; "https://schema.org/" ^ n ])
                        [ "offers"; "potentialAction"; "itemOffered" ]
                    in
                    let pot =
                      List.mem k
                        [
                          "http://schema.org/potentialAction"; "https://schema.org/potentialAction";
                        ]
                    in
                    if k = "@type" || k = "@id" then acc
                    else collect (if passes then sku else None) pot acc child)
                  acc (List.sort compare m)
            | _ -> acc
          in
          let records = List.rev (collect None false [] (`List nodes)) in
          (* A node described in one place and referenced from another takes the referrer's sku. *)
          let records =
            List.map
              (fun (v, sku, potential) ->
                match (sku, Ld.id v) with
                | None, Some id -> (
                    match
                      List.filter_map
                        (fun (pv, psku, _) ->
                          if
                            List.exists
                              (fun r -> Ld.id r = Some id)
                              (Ld.values pv "offers" @ Ld.values pv "potentialAction")
                          then psku
                          else None)
                        records
                    with
                    | [ s ] -> (v, Some s, potential)
                    | _ -> (v, sku, potential))
                | _ -> (v, sku, potential))
              records
          in
          List.iter
            (fun (v, sku, potential) ->
              let offer =
                if Ld.has_type v [ "Offer"; "BuyAction" ] then find_offer ~sku v else None
              in
              let say m fix =
                Ctx.report c offer_data ~el
                  (match offer with Some o -> Printf.sprintf "%s (offer %s)" m o.key | None -> m)
                  ~fix
              in
              if Ld.has_type v [ "Offer" ] then begin
                Option.iter (fun (o : Page.offer) -> Hashtbl.replace matched o.key ()) offer;
                let prices = Ld.values v "price" and codes = Ld.values v "priceCurrency" in
                let price =
                  match prices with
                  | [ p ] ->
                      Option.bind
                        (match p with
                        | `Assoc m -> (
                            match List.assoc_opt "@value" m with
                            | Some (`String s) -> Some s
                            | Some (`Int i) -> Some (string_of_int i)
                            | Some (`Float f) -> Some (Json.shortest_float f)
                            | _ -> None)
                        | _ -> None)
                        Money.decimal
                  | _ -> None
                in
                if prices <> [] && price = None then
                  say "The Offer's price is not one machine-readable decimal."
                    "Write a number such as 12.90, without currency or grouping."
                else if
                  match price with Some p -> String.starts_with ~prefix:"-" p | None -> false
                then
                  Ctx.report c structured_data ~el "The Offer's price is negative."
                    ~fix:"Publish the actual price; model discounts separately.";
                let code = Option.map String.trim (text_of codes) in
                if codes <> [] && (code = Some "" || code = None) then
                  say "The Offer's priceCurrency is empty or not text."
                    "Write the price's currency code, such as EUR.";
                match offer with
                | Some { price = Some (amount, cur); _ } -> (
                    if prices = [] || codes = [] then
                      say "The Offer lacks price or priceCurrency."
                        "Derive both from the offer's config: {{ … }}."
                    else
                      match code with
                      | Some code when not (Text.equal_ci code cur) ->
                          say
                            (Printf.sprintf "The Offer's currency %s is not its offer's %s." code
                               cur)
                            "Derive priceCurrency from the offer's config."
                      | Some _ -> (
                          match (price, Money.scale cur) with
                          | Some p, Some scale when p <> Money.of_minor amount scale ->
                              Ctx.report c structured_data ~el
                                (Printf.sprintf "The Offer's price %s differs from the offer's %s."
                                   p
                                   (Money.show amount cur (Some scale)))
                                ~fix:
                                  "Derive the price from the offer's amountMinor, so search \
                                   results show what checkout charges."
                          | _ -> ())
                      | None -> ())
                | _ ->
                    if prices = [] <> (codes = []) then
                      say "The Offer has a price or a priceCurrency, but not both."
                        "Publish both, or neither for a quote."
              end;
              if Ld.has_type v [ "BuyAction" ] && (potential || offer <> None) then begin
                let ts = targets v in
                if ts = [] then
                  say "The BuyAction has no target or urlTemplate."
                    "Point it at the offer's checkout link.";
                List.iter
                  (fun t ->
                    inspect (-1) t;
                    let public =
                      match Href.parse t with
                      | Ok u ->
                          u.scheme = "https" && Web.public (Href.href (Href.without_fragment u))
                      | Error _ -> false
                    in
                    if not public then
                      Ctx.report c structured_data ~el
                        "The BuyAction's target is not a public https address."
                        ~fix:"Use the hosted checkout link."
                    else
                      match offer with
                      | Some { checkout = Some co; _ }
                        when (not (String.contains t '{'))
                             && Checkout.identity t <> Checkout.identity co ->
                          say "The BuyAction's target is not its offer's checkout link."
                            "Use the offer's checkout from config."
                      | _ -> ())
                  ts
              end)
            records)
        blocks;
      (* ── Discovery: each offer's link, price and Offer on the page ── *)
      let visible =
        lazy
          (match
             List.find_opt (fun i -> Dom.name d i = "body") (List.init (Dom.length d) Fun.id)
           with
          | Some b -> String.lowercase_ascii (A11y.visible_text d b)
          | None -> "")
      in
      let price_visible amount cur =
        match Money.scale cur with
        | Some scale when scale = 1 || scale = 100 ->
            let t = Lazy.force visible in
            let toks = Money.tokens cur in
            List.exists
              (fun (a, b) ->
                Money.minor_of_written (String.sub t a (b - a)) scale = Some amount
                &&
                let before = String.sub t (max 0 (a - 8)) (a - max 0 (a - 8))
                and after = String.sub t b (min (String.length t - b) 8) in
                List.exists (fun tok -> Text.contains before tok || Text.contains after tok) toks)
              (Money.find_amounts t)
        | _ -> true
      in
      List.iter
        (fun (o : Page.offer) ->
          (match Option.bind o.checkout Checkout.identity with
          | Some id when not (Hashtbl.mem usable id) ->
              Ctx.report c discovery
                (Printf.sprintf "The offer %s has no usable link to its checkout as the page loads."
                   o.key)
                ~fix:
                  ("Render <a href=\"{{ page.offers." ^ o.key
                 ^ ".checkout }}\"> outside hidden, inert and closed parts.")
          | _ -> ());
          match o.price with
          | Some (amount, cur) ->
              if amount > 0 && not (price_visible amount cur) then
                Ctx.report c discovery
                  (Printf.sprintf
                     "The price of the offer %s (%s) is not in the page's visible text." o.key
                     (Money.show amount cur (Money.scale cur)))
                  ~fix:
                    "Write the price with its currency next to the offer; a price only in scripts, \
                     images or structured data is invisible.";
              if verified && not (Hashtbl.mem matched o.key) then
                Ctx.report c discovery
                  (Printf.sprintf "The offer %s has no Offer in the JSON-LD." o.key)
                  ~fix:"Describe it in jsonld with the same sku, its price and priceCurrency."
          | None -> ())
        offers)

let checks = [ legal_check; checkout_check ]

(* ── Tests ── *)

let%test "secret-shaped values: Stripe's secret prefixes with a long tail; public keys are fine" =
  secret_at ("x sk_live_" ^ String.make 24 'a') = Some 2
  && secret_at ("whsec_" ^ String.make 16 '9') = Some 0
  && secret_at ("sk_live_sk_live_" ^ String.make 20 'b') = Some 8
  && secret_at ("pk_live_" ^ String.make 30 'a') = None
  && secret_at "sk_test_short" = None
  && secret_at ("rk_test_" ^ String.make 15 'x') = None

let%fixture says ?(offers = []) s part =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = None }) ] with
  | Ok [ ((), Ok doc) ] ->
      Engine.run (Engine.plan checks) (Page.v ~offers ~file:"p" ~bytes:s doc.nodes)
      |> List.exists (fun (f : Diagnostic.t) -> Text.contains f.message part)
  | _ -> false

let%test "legal: a page that sells links a privacy policy; a German one an Impressum" =
  let offer = { Page.key = "kit"; sku = "kit"; name = "Kit"; checkout = None; price = None } in
  says "<a href=https://buy.stripe.com/abc>Buy</a>" "links no privacy policy"
  && says ~offers:[ offer ] "<p>x" "links no privacy policy"
  && says
       "<html lang=de-DE><a href=https://buy.stripe.com/abc>Kaufen</a><a \
        href=/datenschutz>Datenschutz</a>"
       "Impressum"
  && (not
        (says "<a href=https://buy.stripe.com/abc>Buy</a><a href=/legal/privacy>Privacy</a>"
           "privacy"))
  && (not
        (says
           "<html lang=de><a href=https://buy.stripe.com/x>K</a><a href=/d>Datenschutz</a><a \
            href=/i>Impressum</a>"
           "links no"))
  && (not (says "<a href=/blog>Read</a>" "links no"))
  && says "<a href=https://buy.stripe.com/abc>Buy</a><a href=/privacy hidden>Privacy</a>" "privacy"

let%fixture found ?(offers = []) s =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ] with
  | Ok [ ((), Ok doc) ] ->
      Engine.run (Engine.plan checks)
        (Page.v ~offers ~url:"https://x.dev/p/" ~file:"p" ~bytes:s doc.nodes)
      |> List.map (fun (f : Diagnostic.t) -> (Rule_id.to_string f.rule, f.message))
  | _ -> []

let%fixture has l rule part = List.exists (fun (r, m) -> r = rule && Text.contains m part) l
let%fixture none l rule = not (List.exists (fun (r, _) -> r = rule) l)

let%fixture kit =
  {
    Page.key = "kit";
    sku = "kit-1";
    name = "Kit";
    checkout = Some "https://buy.stripe.com/aB1";
    price = Some (1290, "EUR");
  }

let%fixture ld s = {|<script type="application/ld+json">|} ^ s ^ "</script>"

let%test "a page that sells: its link, its price and its Offer" =
  let good =
    ld
      {|{"@context":"https://schema.org","@type":"Product","name":"Kit","sku":"kit-1","offers":{"@type":"Offer","price":"12.90","priceCurrency":"EUR","url":"https://buy.stripe.com/aB1"}}|}
    ^ {|<p>Kit for 12,90 €</p><a href="https://buy.stripe.com/aB1">Buy</a><a href=/privacy>Privacy</a>|}
  in
  let l = found ~offers:[ kit ] good in
  none l "commerce.discovery" && none l "commerce.structured-data" && none l "commerce.offer-data"
  && none l "commerce.checkout"
  && has
       (found ~offers:[ kit ] "<p>Kit</p><a href=/privacy>Privacy</a>")
       "commerce.discovery" "no usable link"
  && has
       (found ~offers:[ kit ] "<p>Kit</p>")
       "commerce.discovery" "12.90 EUR) is not in the page's visible text"
  && has (found ~offers:[ kit ] "<p>Kit</p>") "commerce.discovery" "no Offer in the JSON-LD"
  && has
       (found ~offers:[ kit ] {|<a href="https://buy.stripe.com/aB1" hidden>Buy</a>|})
       "commerce.discovery" "no usable link"

let%test "structured data agrees with the offer" =
  let offer price cur =
    ld
      (Printf.sprintf
         {|{"@context":"https://schema.org","@type":"Offer","sku":"kit-1","price":%s,"priceCurrency":"%s"}|}
         price cur)
  in
  has
    (found ~offers:[ kit ] (offer "\"13.90\"" "EUR"))
    "commerce.structured-data" "price 13.9 differs from the offer's 12.90 EUR"
  && none (found ~offers:[ kit ] (offer "12.9" "EUR")) "commerce.structured-data"
  && has
       (found ~offers:[ kit ] (offer "\"12.90\"" "USD"))
       "commerce.offer-data" "currency USD is not its offer's EUR"
  && has (found ~offers:[ kit ] (offer "\"-1\"" "EUR")) "commerce.structured-data" "negative"
  && has
       (found ~offers:[ kit ] (offer "\"12,90 €\"" "EUR"))
       "commerce.offer-data" "not one machine-readable decimal"
  && has
       (found ~offers:[ kit ]
          (ld
             {|{"@context":"https://schema.org","@type":"Product","sku":"kit-1","potentialAction":{"@type":"BuyAction","target":"http://buy.dev/x"}}|}))
       "commerce.structured-data" "not a public https address"

let%test "links: what Stripe cannot open is an error, what it drops a warning" =
  has
    (found {|<a href="http://buy.stripe.com/aB1">Buy</a>|})
    "commerce.checkout" "not an absolute https URL"
  && has
       (found {|<a href="https://buy.stripe.com/test_aB1">Buy</a>|})
       "commerce.payment-link" "test-mode"
  && has
       (found {|<form action="https://buy.stripe.com/aB1"><button>Buy</button></form>|})
       "commerce.payment-link" "form's target"
  && none (found {|<a href="https://shop.acme.dev/x?ref=1">Shop</a>|}) "commerce.payment-link"
