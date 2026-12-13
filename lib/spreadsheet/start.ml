module W = Workbook
module L = Layout

type guide = { file : string; edition : W.edition; html : string; pdf : string; pages : int }

type input = {
  slug : string;
  name : string;
  seller : string;
  version : string;
  sheets : (string * string) list;
  palette : Xlsx.palette;
}

let esc = Lfm_html.Html.escape_text
let file_name ~slug (e : W.edition) = slug ^ "-" ^ e.key ^ "-start.pdf"
let guide_sheet (ed : L.t) = List.find_opt (fun (l : L.sheet) -> l.kind = "guide") ed.sheets

(* The guide sheet's lines in order, each with its row (from 1) and style. *)
let lines (ed : L.t) =
  match guide_sheet ed with
  | None -> []
  | Some l ->
      List.sort compare
        (List.filter_map
           (fun (c, r) ->
             let sp = L.Cells.find l.cells (c, r) in
             if c = 1 && sp.text <> "" then Some (r, sp.style, sp.text) else None)
           l.order)

let title i ed =
  match List.find_opt (fun (_, style, _) -> style = "title") (lines ed) with
  | Some (_, _, t) -> t
  | None -> if i.name = "" then "Spreadsheet" else i.name

(* "1. Settings: …" and "2) …": the numbered steps of a list. *)
let numbered s =
  let n = String.length s in
  let rec digits k = if k < n && s.[k] >= '0' && s.[k] <= '9' then digits (k + 1) else k in
  let d = digits 0 in
  if d > 0 && d + 1 < n && (s.[d] = '.' || s.[d] = ')') && s.[d + 1] = ' ' then
    Some (String.trim (String.sub s (d + 2) (n - d - 2)))
  else None

(* The guide sheet as HTML: lines before its first heading introduce; under a heading, numbered
   lines are an ordered list and others a list. *)
let steps ed =
  let b = Buffer.create 2048 in
  let items = ref [] and heading = ref false in
  let flush () =
    let its = List.rev !items in
    items := [];
    if its <> [] then
      if not !heading then List.iter (fun t -> Printf.bprintf b "<p>%s</p>" (esc t)) its
      else
        let all = List.for_all (fun t -> numbered t <> None) its in
        let tag = if all then "ol" else "ul" in
        Printf.bprintf b "<%s>%s</%s>" tag
          (String.concat ""
             (List.map
                (fun t ->
                  "<li>" ^ esc (if all then Option.value (numbered t) ~default:t else t) ^ "</li>")
                its))
          tag
  in
  List.iter
    (fun (_, style, text) ->
      match style with
      | "title" -> ()
      | "heading" ->
          flush ();
          heading := true;
          Printf.bprintf b "<h2>%s</h2>" (esc text)
      | _ -> items := text :: !items)
    (lines ed);
  flush ();
  Buffer.contents b

let links i (e : W.edition) =
  ( Option.bind (List.assoc_opt e.key i.sheets) Google.copy_link,
    Option.bind (List.assoc_opt (e.key ^ "-example") i.sheets) Google.copy_link )

let css (pal : Xlsx.palette) =
  Printf.sprintf
    {|%shtml{font:10.5pt/1.45 %s,sans-serif;color:%s}
body{margin:0}
section{margin:0}
.kicker{margin:0;font-size:9pt;font-weight:700;letter-spacing:.08em;text-transform:uppercase;color:%s}
h1{font-size:21pt;line-height:1.2;margin:2pt 0 10pt;color:%s}
h2{font-size:12.5pt;margin:11pt 0 3pt;color:%s}
p{margin:0 0 6pt}
ul,ol{margin:0 0 6pt;padding-left:16pt}
li{margin:0 0 3pt}
.button{display:block;margin:12pt 0 4pt;padding:12pt 16pt;background:%s;color:#fff;text-align:center;font-size:15pt;font-weight:700;text-decoration:none;border-radius:6pt}
.url{font-size:8.5pt;color:%s;text-align:center;margin-bottom:8pt}
.second{text-align:center;font-weight:700}
.second a{color:%s}
.note{color:%s}
footer{margin-top:18pt;padding-top:6pt;border-top:1px solid %s;font-size:8.5pt;color:%s}
|}
    (Lazy.force Face.inline_css) Face.family pal.ink pal.muted pal.accent pal.accent pal.accent
    pal.muted pal.accent pal.muted pal.line pal.muted

let footer i (w : Wording.t) =
  String.concat " \xc2\xb7 "
    (List.filter (( <> ) "")
       [ i.seller; (if i.version = "" then "" else w.version ^ " " ^ i.version) ])

let html i (ed : L.t) =
  let e = ed.edition in
  let w = Wording.for_lang e.language in
  let b = Buffer.create 4096 in
  let add fmt = Printf.bprintf b fmt in
  let name = title i ed in
  add
    {|<!doctype html><html lang="%s"><head><meta charset="utf-8"><title>%s</title><style>%s</style></head><body><section>|}
    (esc e.language) (esc name) (css i.palette);
  add {|<p class="kicker">%s</p><h1>%s</h1>|} (esc w.start_title) (esc name);
  (match links i e with
  | Some copy, example ->
      add {|<a class="button" href="%s">%s</a><p class="url">%s</p>|} (esc copy) (esc w.copy_button)
        (esc copy);
      Option.iter
        (fun ex -> add {|<p class="second"><a href="%s">%s</a></p>|} (esc ex) (esc w.copy_example))
        example;
      add {|<p class="note">%s</p>|} (esc w.sheets_note)
  | None, _ -> add "<p><strong>%s</strong></p>" (esc w.no_link));
  Buffer.add_string b (steps ed);
  add "<h2>%s</h2><ul>%s</ul>" (esc w.need_title)
    (String.concat ""
       (List.map
          (fun t -> "<li>" ^ esc t ^ "</li>")
          [ w.need_sheets; w.need_excel; w.browser; w.computer ]));
  add "<h2>%s</h2><ul>%s</ul>" (esc w.apps_title)
    (String.concat ""
       (List.map (fun t -> "<li>" ^ esc t ^ "</li>") [ w.excel; w.libreoffice; w.numbers ]));
  add "<h2>%s</h2><p>%s</p>" (esc w.licence_title) (esc w.licence);
  (match footer i w with "" -> () | f -> add "<footer>%s</footer>" (esc f));
  add "</section></body></html>";
  Buffer.contents b

let blocks i (ed : L.t) =
  let w = Wording.for_lang ed.edition.language in
  let ours t = (t, `Lfm) in
  let has_link = fst (links i ed.edition) <> None in
  List.map (fun (r, _, text) -> (text, `Guide (r - 1))) (lines ed)
  @ List.map ours
      ((if has_link then [ w.copy_button; w.sheets_note ] else [ w.no_link ])
      @ [
          w.need_sheets;
          w.need_excel;
          w.browser;
          w.computer;
          w.excel;
          w.libreoffice;
          w.numbers;
          w.licence;
        ])

(* Screen margins of about 16 mm, on the edition's paper. *)
let margins = { Lfm_native.Print.top = 45.; bottom = 45.; inner = 51.; outer = 51. }

let print ?(par = Lfm_par.sequential) ~dir i eds =
  let results =
    Lfm_par.map ~heavy:true par
      (fun (ed : L.t) ->
        let e = ed.edition in
        let html = html i ed in
        let size = if Locale.paper e.currency = 1 then (612., 792.) else (595.28, 841.89) in
        Result.map
          (fun (b : Lfm_native.Print.book) ->
            { file = file_name ~slug:i.slug e; edition = e; html; pdf = b.pdf; pages = b.pages })
          (Lfm_native.Print.book ~html ~base:dir ~lang:e.language ~title:(title i ed)
             ~author:i.seller ~size ~margins ~profile:`Screen ~numbers:false))
      eds
  in
  List.fold_right
    (fun r acc ->
      match (r, acc) with Ok g, Ok gs -> Ok (g :: gs) | Error e, _ | _, Error e -> Error e)
    results (Ok [])

let copy ?copy ~locate (w : W.t) i eds =
  let guide_index =
    let rec go k = function
      | [] -> None
      | (s : W.sheet) :: rest -> if s.kind = "guide" then Some k else go (k + 1) rest
    in
    go 0 w.sheets
  in
  let at = function
    | `Guide line -> (
        match guide_index with
        | Some k -> locate (Printf.sprintf "sheets[%d].lines[%d]" k line)
        | None -> locate "sheets")
    | `Lfm -> (
        match guide_index with
        | Some k -> locate (Printf.sprintf "sheets[%d]" k)
        | None -> locate "sheets")
  in
  let seen = Hashtbl.create 16 in
  List.concat_map
    (fun (ed : L.t) ->
      Lfm_check.Text_check.check_blocks ~lang:ed.edition.language ?copy
        (List.map (fun (text, from) -> (text, at from)) (blocks i ed)))
    eds
  |> List.filter (fun (d : Lfm_base.Diagnostic.t) ->
      let k = (d.location, d.message) in
      if Hashtbl.mem seen k then false
      else (
        Hashtbl.replace seen k ();
        true))

(* ── Tests ── *)

let%fixture budget () =
  match Option.map W.read (Lfm_base.Fs.read "testdata/budget/workbook.json") with
  | Some (Ok (w, _)) -> (w, List.map (fun e -> fst (L.make ~now:46000 w e)) w.editions)
  | _ -> failwith "testdata/budget/workbook.json"

let%fixture input ?(sheets = []) () =
  {
    slug = "paycheck-budget";
    name = "Paycheck Budget";
    seller = "Fox & Co";
    version = "1.2";
    sheets;
    palette = Xlsx.palette "#2F5D50";
  }

let%fixture master = "https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit"
let%fixture example = "https://docs.google.com/spreadsheets/d/9ZyXwVuTsRqPoNmLkJiHgFeDcBa/edit"
let%fixture has s sub = Lfm_base.Text.contains s sub

let%test "the guide names the copy link first, then the guide sheet's steps and what each app does"
    =
  let _, eds = budget () in
  let en = List.hd eds in
  let h = html (input ~sheets:[ ("en", master); ("en-example", example) ] ()) en in
  let pos sub = Option.value (Lfm_base.Text.find h sub) ~default:max_int in
  pos
    {|<a class="button" href="https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/copy">|}
  < pos "<h2>Start in three steps</h2>"
  && has h {|href="https://docs.google.com/spreadsheets/d/9ZyXwVuTsRqPoNmLkJiHgFeDcBa/copy"|}
  && has h "<h1>Paycheck &amp; Monthly Budget</h1>"
  && has h "<ol><li>Settings: pick the month"
  && has h "a free Google account"
  && has h "Excel 2016 or newer, Microsoft 365, or Excel for the web"
  && has h "the Etsy app" && has h "Set it up on a computer" && has h "Apple Numbers"
  && has h "LibreOffice"
  && has h "<footer>Fox &amp; Co \xc2\xb7 Version 1.2</footer>"
  && (not (has (html (input ()) en) {|class="button"|}))
  && has (html (input ()) en) "upload it to Google Drive"

let%test "lfm's own wording passes the copy rules in every language it has" =
  List.for_all
    (fun lang ->
      let w = Wording.for_lang lang in
      let found =
        Lfm_check.Text_check.check_blocks ~lang
          (List.map
             (fun t -> (t, Lfm_base.Diagnostic.file "wording.ml"))
             [
               w.sheets_note;
               w.no_link;
               w.need_sheets;
               w.need_excel;
               w.browser;
               w.computer;
               w.excel;
               w.libreoffice;
               w.numbers;
               w.licence;
               w.thanks;
               w.keep;
               w.blank_note;
               w.example_note;
               w.start_note;
             ])
      in
      if found <> [] then
        List.iter (fun (d : Lfm_base.Diagnostic.t) -> prerr_endline (lang ^ ": " ^ d.message)) found;
      found = [])
    Wording.languages

let%test "a guide sheet line the copy rules flag is found at its JSON path" =
  let w, eds = budget () in
  let flagged =
    {
      w with
      sheets =
        List.map
          (fun (s : W.sheet) ->
            if s.kind = "guide" then
              {
                s with
                lines =
                  s.lines
                  @ [
                      W.One "In today's fast-paced world, this seamless template is a game-changer.";
                    ];
              }
            else s)
          w.sheets;
    }
  in
  let eds' = List.map (fun e -> fst (L.make ~now:46000 flagged e)) flagged.editions in
  let at path = Lfm_base.Diagnostic.file ~line:(String.length path) path in
  copy ~locate:at w (input ()) eds = []
  && List.exists
       (fun (d : Lfm_base.Diagnostic.t) ->
         match d.location with Some l -> l.file = "sheets[0].lines[13]" | None -> false)
       (copy ~locate:at flagged (input ()) eds')

let%test
    "each edition's guide prints as a PDF on its paper, the copy button a link, the same bytes \
     twice [budget 600ms: four PDFs laid out and written]" =
  let _, eds = budget () in
  let i = input ~sheets:[ ("en", master) ] () in
  match (print ~dir:"testdata/budget" i eds, print ~dir:"testdata/budget" i eds) with
  | Ok ([ en; de ] as a), Ok b ->
      Sys.getenv_opt "LFM_KEEP_PICTURES"
      |> Option.iter (fun d ->
          List.iter (fun g -> Lfm_base.Fs.write_atomic (Filename.concat d g.file) g.pdf) a);
      en.file = "paycheck-budget-en-start.pdf"
      && de.file = "paycheck-budget-de-start.pdf"
      && String.starts_with ~prefix:"%PDF" en.pdf
      && en.pages >= 1 && en.pages <= 2 && has en.pdf "/URI"
      && has en.pdf "docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/copy"
      && (not (has de.pdf "/URI"))
      (* Headings in a bold face of their own, not the regular one: lfm's fallback has no bold. *)
      && has en.pdf "+Go-Bold"
      && has en.pdf "+GoRegular"
      && List.map (fun g -> g.pdf) a = List.map (fun g -> g.pdf) b
  | Error e, _ | _, Error e ->
      prerr_endline e;
      false
  | _ -> false
