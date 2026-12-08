open Lfm_base

type binding = Empty | Computing of string | Value : 'a Type.Id.t * 'a -> binding

type t = {
  page : Page.t;
  dom : Dom.t;
  styles : Lfm_native.Style.doc option;
  mutable found : Diagnostic.t list;
  mutable facts : binding array;
}

(* Facts are numbered as they are defined, at start-up; a context makes room for all of them. *)
let defined = Atomic.make 0

(* Blitz parsed the same bytes with the same parser: the same elements in the same order. *)
let aligned dom d =
  let module S = Lfm_native.Style in
  S.elements d = Dom.length dom
  &&
  let rec go i =
    i = Dom.length dom || (Text.equal_ci (S.name d i) (Dom.name dom i) && go (i + 1))
  in
  go 0

let make (page : Page.t) =
  let dom = Dom.build ?at:page.at page.nodes in
  let styles, found =
    match page.styles with
    | Some d when not (aligned dom d) ->
        ( None,
          [
            Rule.report Base_rules.internal ~at:(Diagnostic.file page.file)
              "The page's styles do not match its tree, so the style rules did not run."
              ~fix:"Report this to lfm with the page.";
          ] )
    | s -> (s, [])
  in
  { page; dom; styles; found; facts = Array.make (Atomic.get defined) Empty }

let page c = c.page
let dom c = c.dom
let styles c = c.styles
let level c r = c.page.level (Rule.id r)
let enabled c r = level c r <> Some Page.Off

let location c el =
  match el with
  | None -> Diagnostic.file c.page.file
  | Some i ->
      let (a : Lfm_html.Html.at) = Dom.at c.dom i in
      let file = if a.file = "" then c.page.file else a.file in
      if a.line > 0 then Diagnostic.file ~line:a.line file else Diagnostic.file file

let report c r ?el what ~fix =
  match level c r with
  | Some Page.Off -> ()
  | l ->
      let severity = match l with Some (Page.On s) -> Some s | _ -> None in
      c.found <- Rule.report r ?severity ~at:(location c el) what ~fix :: c.found

let findings c = List.rev c.found

module Fact = struct
  type ctx = t
  type 'a t = { name : string; slot : int; id : 'a Type.Id.t; compute : ctx -> 'a }

  let v name compute =
    if not (Domain.is_main_domain ()) then invalid_arg ("Ctx.Fact.v: " ^ name ^ " outside start-up");
    { name; slot = Atomic.fetch_and_add defined 1; id = Type.Id.make (); compute }

  let get : type a. ctx -> a t -> a =
   fun c f ->
    (* A fact defined after this context was made (only in tests) gets room on first use. *)
    if f.slot >= Array.length c.facts then
      c.facts <-
        Array.init (Atomic.get defined) (fun i ->
            if i < Array.length c.facts then c.facts.(i) else Empty);
    match c.facts.(f.slot) with
    | Value (id, v) -> (
        match Type.Id.provably_equal f.id id with
        | Some Equal -> v
        | None -> invalid_arg ("Ctx.Fact.get: " ^ f.name ^ " holds another fact's value"))
    | Computing _ -> invalid_arg ("Ctx.Fact.get: " ^ f.name ^ " needs itself")
    | Empty ->
        c.facts.(f.slot) <- Computing f.name;
        let v =
          try f.compute c
          with e ->
            c.facts.(f.slot) <- Empty;
            raise e
        in
        c.facts.(f.slot) <- Value (f.id, v);
        v
end

(* ── Where the page is: what its references resolve against ── *)

let parse u = Result.to_option (Href.parse u)

(* The page's own address: where it is served, else its configured URL. *)
let url_fact = Fact.v "url" (fun c -> Option.bind (Page.base c.page) parse)

(* A site without a URL is checked at a stand-in origin, the one its files are known under. *)
let stand_in = Href.parse "https://lfm.invalid/" |> Result.get_ok

let base_fact =
  Fact.v "base" (fun c ->
      match Fact.get c url_fact with
      | Some u -> u
      | None -> (
          match Option.bind (Option.map Lfm_native.Style.base c.styles) parse with
          | Some u -> u
          | None -> stand_in))

let url c = Fact.get c url_fact
let base c = Fact.get c base_fact

let resolve c ref =
  let ref = String.trim ref in
  match Href.parse ref with
  | Ok u -> Some u
  | Error _ -> Result.to_option (Href.parse ~base:(base c) ref)

let file_at c ref = Option.map (fun u -> Href.href (Href.without_fragment u)) (resolve c ref)
let asset_at c ref = Option.bind (file_at c ref) c.page.asset
let shipped_at c ref = Option.bind (file_at c ref) c.page.shipped

(* ── Tests ── *)

let%fixture pg ?level s = Page.v ?level ~file:"p.html" ~bytes:s [ Lfm_html.Html.element "p" [] ]

let%fixture rule () =
  match Rule.find (Rule_id.v "test.ctx-rule") with
  | Some r -> r
  | None -> Rule.define "test.ctx-rule" ~severity:Severity.Warning "Only for these tests."

let%test "a fact is computed once per page, on first use" =
  let runs = ref 0 in
  let f =
    Fact.v "count" (fun c ->
        incr runs;
        Dom.length (dom c))
  in
  let c = make (pg "") in
  Fact.get c f = 1 && Fact.get c f = 1 && !runs = 1 && Fact.get (make (pg "")) f = 1 && !runs = 2

let%test "a fact that needs itself is refused by name, and can be asked again" =
  let rec f = lazy (Fact.v "loop" (fun c -> Fact.get c (Lazy.force f) + 1)) in
  let c = make (pg "") in
  match Fact.get c (Lazy.force f) with
  | exception Invalid_argument m -> Text.contains m "loop needs itself"
  | _ -> false

let%test "a finding lands at the element's file and line, else the page's; levels apply" =
  let el = Lfm_html.Html.element "p" [] in
  let c =
    make (Page.v ~file:"p.html" ~bytes:"" ~at:(fun _ -> { file = "card.html"; line = 4 }) [ el ])
  in
  let rule = rule () in
  report c rule ~el:0 "m" ~fix:"f";
  report c rule "whole" ~fix:"f";
  let off = make (pg ~level:(fun _ -> Some Page.Off) "") in
  report off rule "m" ~fix:"f";
  let up = make (pg ~level:(fun _ -> Some (Page.On Severity.Error)) "") in
  report up rule "m" ~fix:"f";
  (match findings c with
    | [ a; b ] ->
        a.location = Some { file = "card.html"; at = Some { line = 4; column = 1 } }
        && b.location = Some { file = "p.html"; at = None }
        && a.severity = Severity.Warning
    | _ -> false)
  && findings off = []
  && (not (enabled off rule))
  && List.map (fun (d : Diagnostic.t) -> d.severity) (findings up) = [ Severity.Error ]
