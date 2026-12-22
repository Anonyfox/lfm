type section =
  | Items of string * string list
  | Text of string * string
  | Buttons of (string * string) list

let esc = Lfm_html.Html.escape_text

let css ~(theme : Theme.t) ~fonts (m : Theme.metrics) =
  let t = theme in
  Printf.sprintf
    {|%sbody{font:%.1fpt/1.45 %s;color:%s;margin:0}
section{margin:0}
.kicker{margin:0;font:600 9pt/1 %s;letter-spacing:.08em;text-transform:uppercase;color:%s}
h1{font:%.0fpt/1.1 %s;color:%s;margin:2mm 0 6mm}
h2{font:600 %.1fpt/1.2 %s;color:%s;margin:7mm 0 2mm;break-after:avoid}
p{margin:0 0 2mm}
ul{margin:0;padding-left:5mm}li{margin:1.2mm 0}
.button{display:block;margin:2mm 0 1mm;padding:4mm 6mm;background:%s;color:#fff;text-decoration:none;border-radius:2mm;font-weight:600}
.url{font-size:8pt;color:%s;word-break:break-all;margin:0 0 3mm}
footer{margin-top:10mm;font-size:8.5pt;color:%s}
|}
    (Css.faces ~inline:false fonts (Theme.families t))
    t.base (Css.family t.text "serif") t.ink
    (Css.family t.heading "sans-serif")
    t.muted (m.h1 *. 1.3) (Css.family t.heading "serif") t.accent m.h3
    (Css.family t.heading "serif") t.ink t.accent t.muted t.muted

let html ~(theme : Theme.t) ~fonts ~paper ~lang ~kicker ~title ~footer sections =
  let m =
    Theme.layout theme paper ~text:(Fonts.regular fonts theme.text)
      ~heading:(Fonts.regular fonts theme.heading)
  in
  let b = Buffer.create 8192 in
  let add fmt = Printf.bprintf b fmt in
  add
    {|<!doctype html><html lang="%s"><head><meta charset="utf-8"><title>%s</title><style>%s</style></head><body><section>|}
    (esc lang) (esc title) (css ~theme ~fonts m);
  add {|<p class="kicker">%s</p><h1>%s</h1>|} (esc kicker) (esc title);
  List.iter
    (function
      | Items (h, l) ->
          add "<h2>%s</h2><ul>%s</ul>" (esc h)
            (String.concat "" (List.map (fun t -> "<li>" ^ esc t ^ "</li>") l))
      | Text (h, p) -> add "<h2>%s</h2><p>%s</p>" (esc h) (esc p)
      | Buttons links ->
          List.iter
            (fun (text, url) ->
              add {|<a class="button" href="%s">%s</a><p class="url">%s</p>|} (esc url) (esc text)
                (esc url))
            links)
    sections;
  if footer <> "" then add "<footer>%s</footer>" (esc footer);
  add "</section></body></html>";
  Buffer.contents b

let footer ~seller ~version word =
  String.concat " \xc2\xb7 "
    (List.filter (( <> ) "") [ seller; (if version = "" then "" else word ^ " " ^ version) ])

(* Go's 18 mm on every side. *)
let margins =
  let m = Css.pt 18. in
  { Lfm_native.Print.top = m; bottom = m; inner = m; outer = m }

let print ?(par = Lfm_par.sequential) ~(theme : Theme.t) ~fonts ~dir ~title ~author pages =
  let files = Fonts.linked fonts (Theme.families theme) in
  let results =
    Lfm_par.map ~heavy:true par
      (fun (lang, (paper : Paper.t), html) ->
        Result.map
          (fun (b : Lfm_native.Print.book) -> (b.pdf, b.pages))
          (Lfm_native.Print.book ~files ~html ~base:dir ~lang ~title ~author
             ~size:(Css.pt paper.width_mm, Css.pt paper.height_mm)
             ~margins ~profile:`Screen ~numbers:false ()))
      pages
  in
  List.fold_right
    (fun r acc ->
      match (r, acc) with Ok g, Ok gs -> Ok (g :: gs) | Error e, _ | _, Error e -> Error e)
    results (Ok [])
