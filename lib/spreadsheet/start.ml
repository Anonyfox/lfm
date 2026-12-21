module W = Workbook
module L = Layout

type guide = { file : string; edition : W.edition; html : string; pdf : string; pages : int }

type input = {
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

let product ~name ed =
  match List.find_opt (fun (_, style, _) -> style = "title") (lines ed) with
  | Some (_, _, t) -> t
  | None -> if name = "" then "Spreadsheet" else name

let title i ed = product ~name:i.name ed
let slug ~name ed = Lfm_base.Slug.make ~max:60 ~fallback:"spreadsheet" (product ~name ed)

(* "1. Settings: …" and "2) …": a numbered step, its number and its text. *)
let numbered s =
  let n = String.length s in
  let rec digits k = if k < n && s.[k] >= '0' && s.[k] <= '9' then digits (k + 1) else k in
  let d = digits 0 in
  if d > 0 && d <= 3 && d + 1 < n && (s.[d] = '.' || s.[d] = ')') && s.[d + 1] = ' ' then
    Some (int_of_string (String.sub s 0 d), String.trim (String.sub s (d + 2) (n - d - 2)))
  else None

(* The guide sheet as HTML, wherever its lines stand: consecutive numbered lines are an ordered
   list, and a plain line after a step belongs to that step. Other plain lines introduce before the
   first heading and are a list under one. *)
let steps ed =
  let b = Buffer.create 2048 in
  let heading = ref false in
  (* The open list: [`Ol last] after step [last], [`Ul] under a heading, or none. *)
  let open_ = ref `None in
  let close () =
    (match !open_ with
    | `Ol _ -> Buffer.add_string b "</li></ol>"
    | `Ul -> Buffer.add_string b "</ul>"
    | `None -> ());
    open_ := `None
  in
  List.iter
    (fun (_, style, text) ->
      match style with
      | "title" -> ()
      | "heading" ->
          close ();
          heading := true;
          Printf.bprintf b "<h2>%s</h2>" (esc text)
      | _ -> (
          match (numbered text, !open_) with
          | Some (n, t), `Ol last when n = last + 1 ->
              Printf.bprintf b "</li><li>%s" (esc t);
              open_ := `Ol n
          | Some (n, t), _ ->
              close ();
              if n = 1 then Printf.bprintf b "<ol><li>%s" (esc t)
              else Printf.bprintf b {|<ol start="%d"><li>%s|} n (esc t);
              open_ := `Ol n
          | None, `Ol _ -> Printf.bprintf b "<br>%s" (esc text)
          | None, `Ul -> Printf.bprintf b "<li>%s</li>" (esc text)
          | None, `None ->
              if !heading then (
                Printf.bprintf b "<ul><li>%s</li>" (esc text);
                open_ := `Ul)
              else Printf.bprintf b "<p>%s</p>" (esc text)))
    (lines ed);
  close ();
  Buffer.contents b

let links i (e : W.edition) =
  ( Option.bind (List.assoc_opt e.key i.sheets) (Lfm_deliver.Google.copy_link Sheets),
    Option.bind (List.assoc_opt (e.key ^ "-example") i.sheets) (Lfm_deliver.Google.copy_link Sheets)
  )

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
    Face.linked_css Face.family pal.ink pal.muted pal.accent pal.accent pal.accent pal.muted
    pal.accent pal.muted pal.line pal.muted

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
  add "<h2>%s</h2><p>%s</p>" (esc w.licence_title)
    (esc (if fst (links i e) = None then w.licence_files else w.licence));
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
          (if has_link then w.licence else w.licence_files);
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
            {
              file = file_name ~slug:(slug ~name:i.name ed) e;
              edition = e;
              html;
              pdf = b.pdf;
              pages = b.pages;
            })
          (Lfm_native.Print.book ~files:Face.paths ~html ~base:dir ~lang:e.language
             ~title:(title i ed) ~author:i.seller ~size ~margins ~profile:`Screen ~numbers:false ()))
      eds
  in
  List.fold_right
    (fun r acc ->
      match (r, acc) with Ok g, Ok gs -> Ok (g :: gs) | Error e, _ | _, Error e -> Error e)
    results (Ok [])

(* The copy rules read only the guide sheet's lines: they are the agent's text, which it can
   rewrite. lfm's own wording around them is fixed, held clean by a test in every language, and
   judged with the agent's lines it would decide copy.machine's verdict on text the agent cannot
   change (it once scored the English wording alone 57). Each line once per language: editions in
   one language repeat the same lines. *)
let prose ~locate (w : W.t) i eds =
  let guide_index =
    let rec go k = function
      | [] -> None
      | (s : W.sheet) :: rest -> if s.kind = "guide" then Some k else go (k + 1) rest
    in
    go 0 w.sheets
  in
  match guide_index with
  | None -> []
  | Some k ->
      let seen = Hashtbl.create 16 in
      List.concat_map
        (fun (ed : L.t) ->
          let lang = Lfm_base.Lang_tag.primary ed.edition.language in
          List.filter_map
            (fun (text, from) ->
              match from with
              | `Guide line when not (Hashtbl.mem seen (lang, line, text)) ->
                  Hashtbl.replace seen (lang, line, text) ();
                  Some
                    (Lfm_deliver.Prose.v ~lang:ed.edition.language
                       ~at:(locate (Printf.sprintf "sheets[%d].lines[%d]" k line))
                       text)
              | _ -> None)
            (blocks i ed))
        eds

(* ── Tests ── *)

(* The guide's lines as compile judges them: through the deliverables' one copy entry point. *)
let%fixture copy ~locate w i eds = Lfm_deliver.Prose.check (prose ~locate w i eds)

let%fixture budget () =
  match Option.map W.read (Lfm_base.Fs.read "testdata/budget/workbook.json") with
  | Some (Ok (w, _)) -> (w, List.map (fun e -> fst (L.make ~now:46000 w e)) w.editions)
  | _ -> failwith "testdata/budget/workbook.json"

let%fixture input ?(sheets = []) () =
  {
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
  (* Without a master, nothing speaks of a copy link as if it existed. *)
  && (not (has (html (input ()) en) "copy link"))
  && has h "the files or the copy link"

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
               w.licence_files;
               w.thanks;
               w.thanks_files;
               w.start_note_files;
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

(* The guide sheet with these lines in place of its own, laid out for every edition. *)
let%fixture with_lines lines =
  let w, _ = budget () in
  let w =
    {
      w with
      sheets =
        List.map
          (fun (s : W.sheet) ->
            if s.kind = "guide" then { s with lines = List.map (fun l -> W.One l) lines } else s)
          w.sheets;
    }
  in
  (w, List.map (fun e -> fst (L.make ~now:46000 w e)) w.editions)

(* The Codex trial (2026-12-13) numbered its steps before any heading, each with a line after it;
   they printed as loose paragraphs. *)
let%test
    "numbered lines are an ordered list wherever they stand, a plain line after a step part of it" =
  let _, eds =
    with_lines
      [
        "# Until Payday";
        "1. Paydays: one row each.";
        "Next is the next payday.";
        "2. Bills: one row per debit.";
        "## More";
        "Filter by payday.";
        "3. Check the counts.";
      ]
  in
  let h = steps (List.hd eds) in
  h
  = "<ol><li>Paydays: one row each.<br>Next is the next payday.</li><li>Bills: one row per \
     debit.</li></ol><h2>More</h2><ul><li>Filter by payday.</li></ul><ol start=\"3\"><li>Check the \
     counts.</li></ol>"
  && steps (List.hd (snd (with_lines [ "Intro."; "1. One."; "2. Two." ])))
     = "<p>Intro.</p><ol><li>One.</li><li>Two.</li></ol>"

let%fixture at_path path = Lfm_base.Diagnostic.file ~line:1 path

let%fixture machine_at (ds : Lfm_base.Diagnostic.t list) =
  List.filter_map
    (fun (d : Lfm_base.Diagnostic.t) ->
      if Lfm_base.Rule_id.to_string d.rule = "copy.machine" then
        Option.map (fun (l : Lfm_base.Diagnostic.location) -> l.file) d.location
      else None)
    ds

let%fixture generated =
  [
    "# Budget";
    "Welcome to your new budget planner, designed to help you take control of your finances with \
     ease and confidence.";
    "This template helps you track your spending, monitor your savings, and achieve your financial \
     goals.";
    "Whether you are a seasoned budgeter or just getting started, this intuitive tool makes \
     managing your money simple and stress-free.";
    "Simply enter your income and expenses, and the dashboard will automatically provide valuable \
     insights into your financial health.";
    "Stay organized, stay motivated, and watch your savings grow as you build healthy money habits \
     that last a lifetime.";
    "Each section has been thoughtfully crafted to provide a seamless experience, ensuring that \
     you can focus on what truly matters.";
    "With its user-friendly layout and powerful features, this planner is the perfect companion \
     for anyone looking to improve their financial well-being.";
    "Take the first step toward financial freedom today and discover how easy budgeting can be \
     when you have the right tools at your fingertips.";
    "Remember, every small step counts, and consistency is the key to long-term success on your \
     financial journey.";
  ]

let%test "copy.machine judges the agent's guide lines, generated ones at their JSON path" =
  let w, eds = with_lines generated in
  let found = copy ~locate:at_path w (input ()) eds in
  machine_at found <> []
  && List.for_all (fun f -> String.starts_with ~prefix:"sheets[0].lines[" f) (machine_at found)

let%test
    "lfm's own wording is never judged with the agent's: beside it, a generated guide would pass" =
  let w, eds = with_lines generated in
  let i = input ~sheets:[ ("en", master) ] () in
  let en = List.hd eds in
  let texts from = List.filter_map (fun (t, f) -> if from f then Some t else None) (blocks i en) in
  let likely ts =
    match Lfm_lang.Machine.analyze [ ("en", ts) ] with
    | Ok [ r ] -> r.estimate.scored && r.estimate.likely
    | _ -> false
  in
  let found = copy ~locate:at_path w i eds in
  (* lfm's fixed wording, judged together with the agent's lines, hid them (score 5 of 100;
     alone 99); judged apart, the agent's lines are found. *)
  (not (likely (texts (fun _ -> true))))
  && likely (texts (function `Guide _ -> true | `Lfm -> false))
  && machine_at found <> []
  (* No finding of any rule lands on the guide sheet itself, where lfm's wording was reported. *)
  && List.for_all
       (fun (d : Lfm_base.Diagnostic.t) ->
         match d.location with Some l -> l.file <> "sheets[0]" | None -> true)
       found

let%test "the budget's own guide lines pass the copy rules alone" =
  let w, eds = budget () in
  copy ~locate:at_path w (input ~sheets:[ ("en", master) ] ()) eds = []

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
      en.file = "paycheck-monthly-budget-en-start.pdf"
      && de.file = "haushaltsbuch-de-start.pdf"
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

let%test
    "an edition is named in its own language: its guide title, else the concept's name, which \
     names a single-language product's files as before" =
  let _, eds = budget () in
  let one title =
    let json =
      Printf.sprintf
        {|{"editions": [{"key": "en", "language": "en", "currency": "USD"}], "sheets": [
  {"key": "start", "name": "Start", "kind": "guide", "lines": [%s"Type your paydays."]},
  {"key": "pay", "name": "Pay", "kind": "table", "rows": 5, "columns": [{"key": "a", "title": "Net", "type": "money"}]}]}|}
        (if title = "" then "" else Printf.sprintf {|"# %s", |} title)
    in
    match W.read json with
    | Ok (w, _) -> fst (L.make ~now:46000 w (List.hd w.editions))
    | Error _ -> failwith "one-language workbook"
  in
  List.map (slug ~name:"Paycheck Budget") eds = [ "paycheck-monthly-budget"; "haushaltsbuch" ]
  && slug ~name:"Paycheck Budget" (one "") = "paycheck-budget"
  && slug ~name:"Paycheck Budget" (one "Paycheck Budget") = "paycheck-budget"
  && slug ~name:"Bis zum Gehalt" (one "Bis zum Gehalt") = "bis-zum-gehalt"
  && slug ~name:"" (one "") = "spreadsheet"
