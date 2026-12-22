module H = Slide_html
module St = Lfm_native.Style
module M = Lfm_lang.Markdown

type over =
  | Lines of { slide : int; lines : int; room : int }
  | Box of { slide : int; part : H.part; need : float; have : float }

(* The layout's viewport: a slide's width at 96 CSS px to the inch. *)
let viewport = (1280, 720)
let base = "https://deck.lfm.invalid/"
let px_to_pt = 0.75

let html c ~papers ~lang slides =
  let marks = ref [] in
  let mark m = marks := m :: !marks in
  let b = Buffer.create 65536 in
  List.iter (H.slide ~mark c b) slides;
  let answer = (H.words lang).answer in
  let papers =
    List.fold_left
      (fun acc (p : Lfm_office.Paper.t) ->
        if List.exists (fun (q : Lfm_office.Paper.t) -> q.key = p.key) acc then acc else p :: acc)
      [] papers
    |> List.rev
  in
  List.iter
    (fun paper ->
      let page = Design.notes_page paper in
      List.iter
        (fun (s : Slide.t) ->
          if s.notes <> [] || s.quiz <> None then (
            Printf.bprintf b {|<section style="position:relative;width:%.2fpt;height:%.2fpt">|}
              page.page_w page.page_h;
            H.notes ~mark c b paper ~answer s;
            Buffer.add_string b "</section>"))
        slides)
    papers;
  (H.document ~lang ~title:"fit" ~css:"html,body{margin:0}" c (Buffer.contents b), List.rev !marks)

type piece = { block : int; box : Design.box; rows : float list }
type t = { overs : over list; pieces : (int * piece list) list }

(* An element as the layout placed it, CSS px from the document's top left. *)
type el = { name : string; x : float; y : float; w : float; h : float }

(* The selected elements grouped by the box they belong to: each [data-fit] div with its children
   and the rows of its tables, in document order. *)
let groups doc ids =
  let out = ref [] and cur = ref None in
  let close () = Option.iter (fun (d, kids) -> out := (d, List.rev kids) :: !out) !cur in
  List.iter
    (fun id ->
      let x, y, w, h = St.box doc ~variant:0 id in
      let e = { name = St.name doc id; x; y; w; h } in
      if e.name = "div" then (
        close ();
        cur := Some (e, []))
      else match !cur with Some (d, kids) -> cur := Some (d, e :: kids) | None -> ())
    ids;
  close ();
  List.rev !out

(* What a box's blocks need, top to bottom, in pt. *)
let extent kids =
  match List.filter (fun e -> e.h > 0.) kids with
  | [] -> 0.
  | k :: rest ->
      let top, bottom =
        List.fold_left
          (fun (t, b) e -> (Float.min t e.y, Float.max b (e.y +. e.h)))
          (k.y, k.y +. k.h)
          rest
      in
      (bottom -. top) *. px_to_pt

(* A content slide's body, block by block: each block's children (rows to their table) placed on
   the slide in pt, from where its box stands. *)
let body_pieces c (s : Slide.t) (m : H.mark) div kids =
  let at e =
    {
      Design.x = Float.fma (e.x -. div.x) px_to_pt m.box.x;
      y = Float.fma (e.y -. div.y) px_to_pt m.box.y;
      w = e.w *. px_to_pt;
      h = e.h *. px_to_pt;
    }
  in
  (* Rows follow their table. *)
  let rec children acc = function
    | [] -> List.rev acc
    | e :: rest when e.name = "tr" -> (
        match acc with
        | (t, rows) :: more -> children ((t, e :: rows) :: more) rest
        | [] -> children acc rest)
    | e :: rest -> children ((e, []) :: acc) rest
  in
  let kids = ref (children [] kids) in
  List.concat
    (List.mapi
       (fun i (bl : M.block) ->
         let n = H.pieces c bl in
         let rec take k acc =
           if k = 0 then List.rev acc
           else
             match !kids with
             | x :: rest ->
                 kids := rest;
                 take (k - 1) (x :: acc)
             | [] -> List.rev acc
         in
         match take n [] with
         | [] -> []
         | (first, rows) :: _ as mine ->
             let boxes = List.map (fun (e, _) -> at e) mine in
             let top = List.fold_left (fun a (b : Design.box) -> Float.min a b.y) infinity boxes in
             let bottom =
               List.fold_left
                 (fun a (b : Design.box) -> Float.max a (b.y +. b.h))
                 neg_infinity boxes
             in
             let f = at first in
             [
               {
                 block = i;
                 box = { f with y = top; h = bottom -. top };
                 rows = List.rev_map (fun r -> r.h *. px_to_pt) rows;
               };
             ])
       s.body)

let layout (c : H.ctx) ~papers ~lang slides =
  let doc, marks = html c ~papers ~lang slides in
  let input = { St.html = doc; base; sheets = [] } in
  match
    St.compute ~files:(H.served c ~base) ~print:viewport
      ~select:"[data-fit],[data-fit]>*,[data-fit]>table tr" ~props:[]
      [ ((), input) ]
  with
  | Error e -> Error e
  | Ok [ (_, Error e) ] -> Error e
  | Ok [ (_, Ok sd) ] -> (
      match St.selected sd with
      | None -> Error "the layout answered no boxes"
      | Some (Error e) -> Error e
      | Some (Ok ids) ->
          let gs = groups sd ids in
          if List.length gs <> List.length marks then
            Error
              (Printf.sprintf "the layout found %d text boxes of %d" (List.length gs)
                 (List.length marks))
          else
            let find n = List.find_opt (fun (s : Slide.t) -> s.n = n) slides in
            let layout n = match find n with Some s -> s.layout | None -> Slide.Content in
            let both = List.combine marks gs in
            let overs =
              List.filter_map
                (fun ((m : H.mark), (_, kids)) ->
                  let need = extent kids in
                  match m.part with
                  | Title ->
                      let lines = int_of_float (Float.round (need /. (m.size *. m.line))) in
                      let room = if layout m.slide = Cover then 3 else 2 in
                      if lines > room then Some (Lines { slide = m.slide; lines; room }) else None
                  | part ->
                      let have =
                        match part with
                        | Notes _ -> m.box.h
                        | _ -> Float.fma (-2.) c.design.pad m.box.h
                      in
                      if need > have +. 0.5 then Some (Box { slide = m.slide; part; need; have })
                      else None)
                both
            in
            let pieces =
              List.filter_map
                (fun ((m : H.mark), (div, kids)) ->
                  match (m.part, find m.slide) with
                  | Body, Some s when s.layout = Content -> Some (s.n, body_pieces c s m div kids)
                  | _ -> None)
                both
            in
            Ok { overs; pieces })
  | Ok _ -> Error "the layout answered another number of documents"

let measure c ~papers ~lang slides = Result.map (fun t -> t.overs) (layout c ~papers ~lang slides)
let pieces t n = Option.value (List.assoc_opt n t.pieces) ~default:[]

let message = function
  | Lines { slide; lines; room } ->
      Printf.sprintf "Slide %d: the title wraps to %d lines; the slide has room for %d." slide lines
        room
  | Box { slide; part = Notes paper; need; have } ->
      Printf.sprintf
        "Slide %d: the speaker notes need %.0f pt of the %.0f pt under the slide on %s and would \
         be cut off in the notes print."
        slide need have paper.label
  | Box { slide; part; need; have } ->
      Printf.sprintf "Slide %d: %s needs %.0f pt of a %.0f pt box and would run off the slide."
        slide (H.part_name part) need have

(* ── Tests ── *)

let%fixture lora () =
  let faces =
    List.map
      (fun name ->
        let bytes = Option.get (Lfm_base.Fs.read ("../book/data/fonts/" ^ name ^ ".bin")) in
        {
          Lfm_office.Fonts.file = name ^ ".ttf";
          bytes;
          face = Result.get_ok (Lfm_office.Sfnt.read bytes);
        })
      [ "Lora-Regular"; "Lora-Bold"; "Lora-Italic"; "Lora-BoldItalic" ]
  in
  { Lfm_office.Fonts.faces; licences = [] }

let%fixture ctx () =
  let fonts = lora () in
  let theme =
    Lfm_office.Theme.resolve
      { Lfm_office.Theme.empty_look with text_font = "Lora"; head_font = "Lora" }
  in
  let face = Lfm_office.Fonts.regular fonts "Lora" in
  {
    H.design = Design.make theme ~text:face ~heading:face;
    fonts;
    pictures = Hashtbl.create 1;
    inline = false;
  }

let%fixture para ?(line = 1) s = { M.kind = Para [ M.run s ]; line; center = false }

let%fixture bullets ?(line = 2) n s =
  {
    M.kind =
      List
        {
          ordered = false;
          items =
            List.init n (fun _ ->
                { M.level = 0; check = false; checked = false; inlines = [ M.run s ] });
        };
    line;
    center = false;
  }

let%fixture slide ?(n = 2) ?(layout = Slide.Content) ?(title = "Fryer checks") ?(notes = []) body =
  {
    Slide.n;
    line = 1;
    layout;
    title = [ M.run title ];
    title_level = 2;
    sub = [];
    body;
    notes;
    quiz = None;
  }

let%fixture sentence = "Check the fryer thermostat before the first batch of the day"

let%fixture found ?(papers = [ Lfm_office.Paper.a4 ]) slides =
  match measure (ctx ()) ~papers ~lang:"en" slides with
  | Ok l -> List.map message l
  | Error e -> [ "error: " ^ e ]

let%test "a body that fits is quiet; one bullet more runs off, and a column is held to its own box"
    =
  let cols left right =
    {
      M.kind = Columns { cols = [ [ bullets 2 left ]; [ bullets 2 right ] ]; widths = [ 1.; 1. ] };
      line = 2;
      center = false;
    }
  in
  found
    [
      slide ~n:2 [ bullets 9 sentence ];
      slide ~n:3 [ bullets 10 sentence ];
      slide ~n:4 ~layout:Two [ cols (String.concat " " (List.init 3 (fun _ -> sentence))) "Short" ];
    ]
  = [
      "Slide 3: the body needs 356 pt of a 324 pt box and would run off the slide.";
      "Slide 4: the left column needs 360 pt of a 324 pt box and would run off the slide.";
    ]

let%test "a title holds two lines, three on the cover; a third on a slide is found" =
  let long k = String.concat " " (List.init k (fun _ -> "Thermostat checks")) in
  found
    [
      slide ~n:1 ~layout:Cover ~title:(long 4) [];
      slide ~n:2 ~title:(long 4) [ para "Body" ];
      slide ~n:3 ~title:(long 6) [ para "Body" ];
    ]
  = [ "Slide 3: the title wraps to 3 lines; the slide has room for 2." ]

(* Measured in the theme's text face (Lora here), the face the notes print in. *)
let%test "speaker notes are held to the box under the slide on each paper" =
  let notes k = [ para (String.concat " " (List.init k (fun _ -> sentence ^ "."))) ] in
  found
    ~papers:[ Lfm_office.Paper.a4; Lfm_office.Paper.letter ]
    [ slide ~n:2 ~notes:(notes 10) [ para "Body" ]; slide ~n:3 ~notes:(notes 60) [ para "Body" ] ]
  = [
      "Slide 3: the speaker notes need 748 pt of the 436 pt under the slide on A4 and would be cut \
       off in the notes print.";
      "Slide 3: the speaker notes need 730 pt of the 376 pt under the slide on US Letter and would \
       be cut off in the notes print.";
    ]
