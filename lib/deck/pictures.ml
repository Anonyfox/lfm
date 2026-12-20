module T = Lfm_office.Theme
open Lfm_deliver.Painted.Frame

type image = Lfm_deliver.Painted.image = { name : string; jpeg : string }
type shot = { title : string; facts : string; cover : string }
type page = { jpeg : string; ratio : float }
type plan = { file : string; html : string; files : Lfm_native.Style.file list }

let esc = Lfm_html.Html.escape_text
let wide = 9. /. 16.

let doc ~faces ~family (t : T.t) body =
  Printf.sprintf
    {|<!doctype html><html><head><meta charset="utf-8"><style>%s
html,body{margin:0;width:%dpx;height:%dpx;overflow:hidden}
body{display:flex;align-items:center;justify-content:center;font:600 28px/1.3 %s;color:%s;background:radial-gradient(circle at 50%% 35%%,#fff 0,%s 85%%)}
.slide{background:#fff;box-shadow:0 2px 6px rgba(0,0,0,.10),0 22px 50px rgba(0,0,0,.16);display:block}
.col{display:flex;flex-direction:column;align-items:center;gap:26px}
.cap{font-size:30px;text-align:center;max-width:1380px}
.head{margin:0;max-width:1380px;text-align:center;line-height:1.12;overflow-wrap:break-word}
.row{display:flex;gap:34px;align-items:flex-end}
.tile{display:flex;flex-direction:column;align-items:center;gap:12px;font-size:19px;text-align:center}
.works{display:flex;gap:28px;font-size:28px}
.works div{display:flex;align-items:center;gap:12px;background:#fff;border-radius:14px;padding:22px 30px;box-shadow:0 10px 28px rgba(0,0,0,.12);white-space:nowrap}
</style></head><body>%s</body></html>|}
    faces width height family t.ink (T.tint t.accent 0.86) body

let img jpeg ~w ~h =
  Printf.sprintf {|<img class="slide" src="%s" alt="" style="height:%.0fpx;width:%.0fpx">|}
    (page_url jpeg) h w

let plan ~lang ~name ~theme:(t : T.t) ~fonts ~langs ~notes ~quiz shots =
  match shots with
  | [] -> []
  | first :: rest ->
      let w = Wording.for_lang lang in
      let heading = Lfm_office.Fonts.of_family fonts t.heading in
      let faces =
        Lfm_office.Css.faces ~inline:false fonts (if t.heading = "" then [] else [ t.heading ])
      in
      let family =
        if t.heading = "" then "sans-serif"
        else "\"" ^ String.concat "" (String.split_on_char '"' t.heading) ^ "\",sans-serif"
      in
      let doc = doc ~faces ~family t in
      let pages = List.filter_map (Option.map (fun (p : page) -> p.jpeg)) [ notes; quiz ] in
      let files =
        List.sort_uniq compare
          (List.map
             (fun jpeg -> { Lfm_native.Style.url = base ^ page_url jpeg; data = jpeg })
             (List.map (fun s -> s.cover) shots @ pages))
        @ List.map
            (fun (f : Lfm_office.Fonts.face) ->
              {
                Lfm_native.Style.url = base ^ Lfm_office.Fonts.folder ^ "/" ^ f.file;
                data = f.bytes;
              })
            heading
      in
      let slug title = Lfm_base.Slug.make ~max:40 ~fallback:"deck" title in
      let mk file body = { file; html = doc body; files } in
      let avg =
        match Lfm_office.Fonts.regular fonts t.heading with
        | Some f when f.avg_char > 0.3 -> f.avg_char
        | _ -> 0.55
      in
      let opening =
        let size, tall = headline ~avg name and gap = 36 in
        let h = Float.min (1380. *. wide) (float_of_int (1060 - tall - gap)) in
        mk
          ("01-" ^ slug first.title ^ ".jpg")
          (Printf.sprintf
             {|<div class="col" style="gap:%dpx"><h1 class="head" style="font-size:%dpx;color:%s">%s</h1>%s</div>|}
             gap size t.accent (esc name)
             (img first.cover ~w:(h /. wide) ~h))
      in
      let together =
        match shots with
        | [] | [ _ ] -> []
        | _ ->
            let shown = List.filteri (fun i _ -> i < 4) shots in
            let k = List.length shown in
            let n = float_of_int k in
            let tw = float_of_int (1380 - (34 * (k - 1))) /. n in
            [
              mk "02-decks.jpg"
                (Printf.sprintf
                   {|<div class="col"><div class="cap">%s</div><div class="row">%s</div></div>|}
                   (esc (Wording.count w (List.length shots)))
                   (String.concat ""
                      (List.map
                         (fun s ->
                           Printf.sprintf
                             {|<div class="tile" style="max-width:%.0fpx">%s<span>%s</span></div>|}
                             tw
                             (img s.cover ~w:tw ~h:(tw *. wide))
                             (esc s.title))
                         shown)));
            ]
      in
      let next () = List.length together + 2 in
      let each =
        List.filteri (fun i _ -> i < max_images - 4) rest
        |> List.mapi (fun i s ->
            mk
              (Printf.sprintf "%02d-%s.jpg" (i + next ()) (slug s.title))
              (Printf.sprintf {|<div class="col">%s<div class="cap">%s<br>%s</div></div>|}
                 (img s.cover ~w:1380. ~h:(1380. *. wide))
                 (esc s.title) (esc s.facts)))
      in
      let after = next () + List.length each in
      let printed =
        match (notes, quiz) with
        | None, None -> []
        | _ ->
            let page (p : page) =
              let h = 880. in
              img p.jpeg ~w:(h /. p.ratio) ~h
            in
            let cap =
              String.concat " \xc2\xb7 "
                (List.concat
                   [
                     (if notes <> None then [ w.notes ] else []);
                     (if quiz <> None then [ w.quiz_file; w.answer_key ] else []);
                   ])
            in
            [
              mk
                (Printf.sprintf "%02d-%s-notes.jpg" after (slug first.title))
                (Printf.sprintf
                   {|<div class="col"><div class="row">%s</div><div class="cap">%s</div></div>|}
                   (String.concat "" (List.filter_map (Option.map page) [ notes; quiz ]))
                   (esc (String.capitalize_ascii cap)));
            ]
      in
      let works =
        mk
          (Printf.sprintf "%02d-works-with.jpg" (after + List.length printed))
          (Printf.sprintf
             {|<div class="col"><div class="cap">%s</div><div class="works"><div>PowerPoint%s</div><div>Google Slides%s</div><div>Keynote%s</div><div>LibreOffice%s</div></div><div class="cap">%s<br>%s</div></div>|}
             (esc w.works_with) tick tick tick tick
             (esc
                (Wording.fill w.languages
                   (String.concat " \xc2\xb7 " (List.map String.uppercase_ascii langs))))
             (esc w.fonts_included))
      in
      (opening :: together) @ each @ printed @ [ works ]

(* ── Painting: each page once, kept by its content (Lfm_deliver.Painted) ── *)

let paint plans =
  let files = List.sort_uniq compare (List.concat_map (fun (p : plan) -> p.files) plans) in
  Lfm_deliver.Painted.listing ~files (List.map (fun (p : plan) -> (p.file, p.html)) plans)

(* ── Tests ── *)

let%fixture dir = "testdata/briefing"
let%fixture in_tree f = Lfm_base.Fs.fixture_tree "testdata/briefing" f

let%fixture fonts () =
  in_tree @@ fun () ->
  fst
    (Lfm_office.Fonts.load
       ~rules:{ Lfm_office.Fonts.fonts = Deck_rules.fonts; faces = Deck_rules.faces }
       ~dir ~shown:dir)

let%fixture theme () = { T.base with text = "Lora"; heading = "Lora"; accent = "#9C3B22" }
let%fixture shot ?(cover = "\xff\xd8 slide") title = { title; facts = "4 slides"; cover }
let%fixture notes () = Some { jpeg = "notes"; ratio = 297. /. 210. }
let%fixture has s sub = Lfm_base.Text.contains s sub

let%test
    "the images in shop order: the first cover under the name, all covers, each further, notes, \
     works with" =
  let ps =
    plan ~lang:"en" ~name:"Fire Safety Kit" ~theme:(theme ()) ~fonts:(fonts ())
      ~langs:[ "de"; "en" ] ~notes:(notes ())
      ~quiz:(Some { jpeg = "quiz"; ratio = 297. /. 210. })
      [ shot "Fire Safety"; shot ~cover:"b" "Evacuation Drill"; shot ~cover:"c" "First Aid" ]
  in
  List.map (fun p -> p.file) ps
  = [
      "01-fire-safety.jpg";
      "02-decks.jpg";
      "03-evacuation-drill.jpg";
      "04-first-aid.jpg";
      "05-fire-safety-notes.jpg";
      "06-works-with.jpg";
    ]
  && has (List.hd ps).html "Fire Safety Kit</h1>"
  && has (List.nth ps 1).html "3 decks"
  && has (List.nth ps 2).html "Evacuation Drill<br>4 slides"
  && has (List.nth ps 4).html "Speaker notes \xc2\xb7 Quiz \xc2\xb7 Answer key"
  && has (List.nth ps 5).html ("Google Slides" ^ tick)
  && has (List.nth ps 5).html "Languages: DE \xc2\xb7 EN<br>Fonts included"
  && has (List.hd ps).html {|@font-face{font-family:"Lora";src:url("fonts/|}
  && List.for_all (fun p -> not (has p.html "\xe2\x9c\x93")) ps

let%test "one deck has no image of all decks; no notes, no notes image; no shots, no images" =
  let one =
    plan ~lang:"de" ~name:"x" ~theme:(theme ()) ~fonts:(fonts ()) ~langs:[ "de" ] ~notes:None
      ~quiz:None
      [ shot "A" ]
  in
  List.map (fun p -> p.file) one = [ "01-a.jpg"; "02-works-with.jpg" ]
  && has (List.nth one 1).html "Läuft mit"
  && plan ~lang:"en" ~name:"x" ~theme:(theme ()) ~fonts:(fonts ()) ~langs:[] ~notes:(notes ())
       ~quiz:None []
     = []

let%test "twenty images at most, the works-with image last" =
  let ps =
    plan ~lang:"en" ~name:"Kit" ~theme:(theme ()) ~fonts:(fonts ()) ~langs:[ "en" ]
      ~notes:(notes ()) ~quiz:None
      (List.init 30 (fun k -> shot ~cover:(string_of_int k) (Printf.sprintf "Deck %d" k)))
  in
  List.length ps = max_images && (List.nth ps 19).file = "20-works-with.jpg"
