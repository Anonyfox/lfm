open Lfm_base
module M = Lfm_lang.Markdown

let at (d : Source.t) line = Diagnostic.file ~line d.file

(* document.content: what reads as filler, shouting, emoji or generated, and a document without
   fields. *)
let content (d : Source.t) =
  let seen = Hashtbl.create 8 in
  let found =
    List.concat_map
      (fun (line, text) ->
        List.filter_map
          (fun (i : Lfm_lang.Sample.issue) ->
            if Hashtbl.mem seen (line, i.message) then None
            else (
              Hashtbl.replace seen (line, i.message) ();
              Some (Rule.report Document_rules.content ~at:(at d line) i.message ~fix:i.hint)))
          (Lfm_lang.Sample.issues text))
      (Source.texts d)
    @ List.map
        (fun (line, message, fix) ->
          Rule.report Document_rules.content ~at:(at d line) message ~fix)
        (Lfm_lang.Tells.findings ~lang:d.lang (Source.texts d))
  in
  if Source.fields d = 0 then
    found
    @ [
        Rule.report Document_rules.content ~at:(at d 1)
          (Printf.sprintf "%s has no fields for the buyer to replace." d.key)
          ~fix:
            "Mark what the buyer changes as ==…==, such as ==Margaret Ellison==; lfm highlights it \
             in every app.";
      ]
  else found

(* The width a block's pictures and tables have, in mm: the text width, a column's share less the
   gutter (none after the last), a box less its padding. As the writer lays them out. *)
let gutter = 8.
let box_inset = 10.5

let rec each_width f width (blocks : M.block list) =
  List.iter
    (fun (b : M.block) ->
      f width b;
      match b.kind with
      | Box bs -> each_width f (width -. box_inset) bs
      | Columns { cols; widths } ->
          let total = List.fold_left ( +. ) 0. widths in
          let n = List.length cols in
          List.iteri
            (fun i col ->
              let share = List.nth widths i /. total in
              let w = Float.fma share width (-.(if i < n - 1 then gutter else 0.)) in
              each_width f w col)
            cols
      | _ -> ())
    blocks

(* document.design: wide tables, figures aligned left, pictures under 150 dpi where they print. *)
let design (d : Source.t) ~(pictures : (string, Lfm_office.Images.picture) Hashtbl.t) ~text_width =
  let out = ref [] in
  let add line message fix =
    out := Rule.report Document_rules.design ~at:(at d line) message ~fix :: !out
  in
  each_width
    (fun width (b : M.block) ->
      match b.kind with
      | Table t ->
          let cols = List.length t.align in
          if cols > 7 then
            add b.line
              (Printf.sprintf "A table with %d columns." cols)
              "Keep tables to seven columns on a page; split it or move details into a list.";
          List.iteri
            (fun i a ->
              if a = Some M.Left && M.numeric t i then
                add b.line
                  (Printf.sprintf "Column %d holds numbers but is aligned left." (i + 1))
                  "Leave the column's alignment out (---) and lfm aligns numbers right, so digits \
                   line up.")
            t.align
      | Image fig -> (
          match Hashtbl.find_opt pictures fig.src with
          | Some p ->
              let w, _ = Lfm_office.Images.size_mm fig.size p ~width in
              if w > 0. then
                let dpi = float_of_int p.px /. (w /. 25.4) in
                if dpi < 150. then
                  add b.line
                    (Printf.sprintf "%s prints at %.0f dpi." fig.src dpi)
                    "Use a picture of at least 150 dpi at its printed width, 300 for photos, or \
                     print it smaller."
          | None -> ())
      | _ -> ())
    text_width d.blocks;
  List.rev !out

(* document.faces: characters the Look's families do not draw ({!Lfm_office.Coverage}). *)
let coverage (d : Source.t) ~text ~heading =
  let c = Lfm_office.Coverage.create ~text ~heading in
  Lfm_office.Coverage.blocks c d.blocks;
  Lfm_office.Coverage.scan c Body ~line:1 (d.header ^ Source.footer_text d);
  Lfm_office.Coverage.findings c ~rule:Document_rules.faces ~at:(at d)

(* document.theme: the colours on white and the tint, and the measure on each paper; office.theme:
   what it keeps of Office's own default theme. *)
let theme ~(metrics : Lfm_office.Theme.metrics list) ~concept ~line =
  let colours = match metrics with m :: _ -> Lfm_office.Theme.color_problems m.theme | [] -> [] in
  let measures =
    List.concat_map
      (fun (m : Lfm_office.Theme.metrics) ->
        List.map
          (fun p -> Printf.sprintf "%s (%s)" p m.paper.label)
          (Lfm_office.Theme.measure_problems m))
      metrics
  in
  List.map
    (fun msg ->
      Rule.report Document_rules.theme ~at:(Diagnostic.file ~line concept) msg
        ~fix:Lfm_office.Theme.design_hint)
    (colours @ measures)
  @
  match metrics with
  | m :: _ -> Lfm_office.Office_rules.stock m.theme ~at:(Diagnostic.file ~line concept)
  | [] -> []

let%fixture doc body =
  fst (Source.read ~key:"t" ~lang:"en" ~file:"en/t.md" ("---\ntitle: T\n---\n" ^ body))

let%test "filler and a document without fields are content warnings" =
  let msgs d = List.map (fun (x : Diagnostic.t) -> x.message) (content d) in
  msgs (doc "Dear John Doe,\n")
  = [ "\"John Doe\" reads as filler."; "t has no fields for the buyer to replace." ]
  && msgs (doc "Dear ==Margaret Ellison==,\n") = []

let%test "wide tables and left-aligned figures are design warnings; a written right column is quiet"
    =
  let t =
    "| a | b | c | d | e | f | g | h |\n\
     | :-- | --- | --- | --- | --- | --- | --- | --- |\n\
     | 12 % | x | x | x | x | x | x | x |\n"
  in
  List.map
    (fun (x : Diagnostic.t) -> x.message)
    (design (doc t) ~pictures:(Hashtbl.create 1) ~text_width:170.)
  = [ "A table with 8 columns."; "Column 1 holds numbers but is aligned left." ]

let%test "columns narrow what lies in them, the gutter after every column but the last" =
  let widths = ref [] in
  each_width
    (fun w (b : M.block) -> match b.kind with Para _ -> widths := w :: !widths | _ -> ())
    100. (doc "::: columns 1 1\nA\n+++\nB\n:::\n").blocks;
  List.rev !widths = [ 42.; 50. ]
