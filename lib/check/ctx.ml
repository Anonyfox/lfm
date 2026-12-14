open Lfm_base

type binding = Empty | Computing of string | Value : 'a Type.Id.t * 'a -> binding

type t = {
  page : Page.t;
  dom : Dom.t;
  styles : Lfm_native.Style.doc option;
  mutable found : (Diagnostic.t * int option) list;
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
  let found = List.map (fun d -> (d, None)) found in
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
      (* An element without a line of its own (one the parser implied) is where its parent is. *)
      let rec written i =
        let (a : Lfm_html.Html.at) = Dom.at c.dom i in
        if a.line > 0 || Dom.parent c.dom i < 0 then a else written (Dom.parent c.dom i)
      in
      let a = written i in
      let file = if a.file = "" then c.page.file else a.file in
      if a.line > 0 then Diagnostic.file ~line:a.line file else Diagnostic.file file

let report c r ?el what ~fix =
  match level c r with
  | Some Page.Off -> ()
  | l ->
      let severity = match l with Some (Page.On s) -> s | _ -> Rule.severity r in
      c.found <- (Rule.at_level severity r ~at:(location c el) what ~fix, el) :: c.found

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
          try Lfm_base.Prof.tally ("fact " ^ f.name) (fun () -> f.compute c)
          with e ->
            c.facts.(f.slot) <- Empty;
            raise e
        in
        c.facts.(f.slot) <- Value (f.id, v);
        v
end

let paper c = c.page.paper
let this c = if c.page.paper = None then "this page" else "this printable"
let readers c = if c.page.paper = None then "visitors" else "buyers"

(* "page 3", "pages 3–5", "pages 2, 4 and 7". *)
let pages_text ps =
  let ps = List.sort_uniq compare ps in
  let rec runs = function
    | [] -> []
    | x :: rest -> (
        match runs rest with (a, b) :: more when a = x + 1 -> (x, b) :: more | r -> (x, x) :: r)
  in
  let one (a, b) =
    if a = b then string_of_int a
    else if b = a + 1 then Printf.sprintf "%d, %d" a b
    else Printf.sprintf "%d–%d" a b
  in
  match runs ps with
  | [ (a, b) ] when a = b -> "page " ^ string_of_int a
  | rs when List.length rs > 4 ->
      Printf.sprintf "%d pages from %d to %d" (List.length ps) (List.hd ps)
        (List.nth ps (List.length ps - 1))
  | rs -> "pages " ^ Text.list_and (List.map one rs)

(* Each element's printed page (0-based), -1 outside every page or on a screen. *)
let page_of_fact =
  Fact.v "page_of" @@ fun c ->
  let n = Dom.length c.dom in
  let pages = Array.make n (-1) in
  (match c.page.paper with
  | Some p ->
      Array.iteri
        (fun k s ->
          if s >= 0 && s < n then
            for i = s to Dom.last c.dom s do
              pages.(i) <- k
            done)
        p.sections
  | None -> ());
  pages

let page_of c = Fact.get c page_of_fact

(* A fix with its numbers left out: findings that ask for the same fix are one finding about other
   data, as a loop prints it ("an image of 1200 px across", "of 900 px"). *)
let remedy fix =
  let b = Buffer.create (String.length fix) in
  String.iteri
    (fun i ch ->
      match ch with
      | '0' .. '9' ->
          if i = 0 || not (match fix.[i - 1] with '0' .. '9' -> true | _ -> false) then
            Buffer.add_char b '0'
      | ch -> Buffer.add_char b ch)
    fix;
  Buffer.contents b

(* On paper, a template line in a loop prints on many pages and is fixed once: one finding per rule,
   line and fix, naming its pages, and how many more like it the line printed. *)
let grouped c found =
  let pages = page_of c in
  let groups = Hashtbl.create 16 and order = ref [] in
  List.iter
    (fun ((d : Diagnostic.t), el) ->
      let k = (d.rule, d.location, remedy d.fix) in
      let page =
        match el with Some i when i >= 0 && i < Array.length pages -> pages.(i) | _ -> -1
      in
      let ps0 = if page >= 0 then [ page + 1 ] else [] in
      match Hashtbl.find_opt groups k with
      | Some (first, messages, ps) ->
          Hashtbl.replace groups k
            ( first,
              (if List.mem d.message messages then messages else d.message :: messages),
              ps0 @ ps )
      | None ->
          order := k :: !order;
          Hashtbl.replace groups k (d, [ d.message ], ps0))
    found;
  List.rev_map
    (fun k ->
      let (d : Diagnostic.t), messages, ps = Hashtbl.find groups k in
      let base =
        if String.ends_with ~suffix:"." d.message then
          String.sub d.message 0 (String.length d.message - 1)
        else d.message
      in
      let more =
        match List.length messages - 1 with
        | 0 -> ""
        | k -> Printf.sprintf "; %d more like it from this line" k
      in
      let on = if ps = [] then "" else Printf.sprintf " (%s)" (pages_text ps) in
      if more = "" && on = "" then d else { d with message = base ^ more ^ on ^ "." })
    !order

let findings c =
  let found = List.rev c.found in
  match c.page.paper with Some _ -> grouped c found | None -> List.map fst found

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

let made_at c ref =
  if String.starts_with ~prefix:"data:" ref then c.page.made ref
  else match file_at c ref with Some u -> c.page.made u | None -> Lfm_native.Provenance.Unknown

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

let%test "on paper, findings merge when they ask for the same fix, numbers aside" =
  remedy "Use an image of 1200 px across or more." = remedy "Use an image of 900 px across or more."
  && remedy "Set the text in a typeface the concept declares."
     <> remedy "Use a colour of the concept's Palette."

let%test "pages as findings name them" =
  pages_text [ 3 ] = "page 3"
  && pages_text [ 3; 4; 5 ] = "pages 3–5"
  && pages_text [ 2; 4; 7 ] = "pages 2, 4 and 7"
  && pages_text (List.init 52 (fun k -> 4 + (2 * k))) = "52 pages from 4 to 106"
