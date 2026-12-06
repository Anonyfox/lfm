(* The commerce family's first part: secret keys that must never ship, and the legal links a page
   that sells needs. Checkout links, prices and structured offers come with the JSON-LD facts. *)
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

let rules = [ secrets; legal ]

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
      let privacy = ref false and imprint = ref false and lang = ref "" in
      let visit i =
        if Dom.name d i = "html" then (
          if !lang = "" then
            lang := String.lowercase_ascii (Option.value ~default:"" (Dom.attr d i "lang")))
        else if not (Dom.in_template d i) then
          match Dom.attr d i "href" with
          | None -> ()
          | Some href ->
              if stripe_checkout href then sells := true;
              if not (A11y.unexposed d i) then begin
                let about = String.lowercase_ascii (A11y.control_name c i ^ " " ^ href) in
                if contains_any about [ "datenschutz"; "privacy"; "privacidad"; "confidentialit" ]
                then privacy := true;
                if contains_any about [ "impressum"; "imprint"; "legal notice"; "mentions légales" ]
                then imprint := true
              end
      in
      let finish () =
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

let checks = [ legal_check ]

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
