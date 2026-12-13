module T = Lfm_office.Theme

type image = { name : string; jpeg : string }
type shot = { title : string; jpeg : string; ratio : float }
type plan = { file : string; html : string; files : Lfm_native.Style.file list }

let width = 1500
let height = 1125
let scale = 2.
let max_images = 20
let max_bytes = 1024 * 1024
let base = "https://lfm.invalid/"
let esc = Lfm_html.Html.escape_text

(* A check mark drawn, not typed: a Look's faces rarely have ✓, and a character they lack would be
   drawn from the machine's fonts, so the image would differ from one machine to the next. *)
let tick =
  {|<svg class="tick" viewBox="0 0 24 24" width="26" height="26"><path d="M4 12.5l5 5L20 6.5" fill="none" stroke="#1F7A4D" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round"/></svg>|}

let doc ~faces ~family (t : T.t) body =
  Printf.sprintf
    {|<!doctype html><html><head><meta charset="utf-8"><style>%s
html,body{margin:0;width:%dpx;height:%dpx;overflow:hidden}
body{display:flex;align-items:center;justify-content:center;font:600 28px/1.3 %s;color:%s;background:radial-gradient(circle at 50%% 35%%,#fff 0,%s 85%%)}
.page{background:#fff;box-shadow:0 2px 6px rgba(0,0,0,.10),0 22px 50px rgba(0,0,0,.16);display:block}
.col{display:flex;flex-direction:column;align-items:center;gap:26px}
.cap{font-size:30px;text-align:center;max-width:1380px}
.head{margin:0;max-width:1380px;text-align:center;line-height:1.12;overflow-wrap:break-word}
.row{display:flex;gap:34px;align-items:flex-end}
.tile{display:flex;flex-direction:column;align-items:center;gap:12px;font-size:19px;text-align:center}
.works{display:flex;gap:28px;font-size:28px}
.works div{display:flex;align-items:center;gap:12px;background:#fff;border-radius:14px;padding:22px 30px;box-shadow:0 10px 28px rgba(0,0,0,.12);white-space:nowrap}
</style></head><body>%s</body></html>|}
    faces width height family t.ink (T.tint t.accent 0.86) body

(* The thumbnail's headline: the product's name as large as a line holds it, from 88 px down to
   56 px, then more lines; its height from its length alone, so the page below takes the rest. *)
let headline ~avg name =
  let chars = float_of_int (max 1 (Lfm_base.Utf8.length name)) in
  let size = Float.max 56. (Float.min 88. (1380. /. (avg *. chars))) in
  let lines = Float.max 1. (Float.ceil ((size *. avg *. chars /. 1380.) -. 1e-6)) in
  (int_of_float size, int_of_float (Float.ceil (lines *. size *. 1.12)))

let hex s = Digest.to_hex (Digest.string s)

let plan ~lang ~name ~theme:(t : T.t) ~fonts ~editions shots =
  match shots with
  | [] -> []
  | first :: rest ->
      let w = Wording.for_lang lang in
      let heading = Fonts.of_family fonts t.heading in
      let faces = Start.font_faces fonts (if t.heading = "" then [] else [ t.heading ]) in
      let family =
        if t.heading = "" then "sans-serif"
        else "\"" ^ String.concat "" (String.split_on_char '"' t.heading) ^ "\",sans-serif"
      in
      let doc = doc ~faces ~family t in
      let url (s : shot) = "pages/" ^ hex s.jpeg ^ ".jpg" in
      let page (s : shot) h =
        Printf.sprintf {|<img class="page" src="%s" alt="" style="height:%.0fpx;width:%.0fpx">|}
          (url s) h (h /. s.ratio)
      in
      let files =
        List.sort_uniq compare
          (List.map
             (fun (s : shot) -> { Lfm_native.Style.url = base ^ url s; data = s.jpeg })
             shots)
        @ List.map
            (fun (f : Fonts.face) ->
              { Lfm_native.Style.url = base ^ Fonts.folder ^ "/" ^ f.file; data = f.bytes })
            heading
      in
      let slug title = Lfm_base.Slug.make ~max:40 ~fallback:"document" title in
      let mk file body = { file; html = doc body; files } in
      let avg =
        match Fonts.regular fonts t.heading with
        | Some f when f.avg_char > 0.3 -> f.avg_char
        | _ -> 0.55
      in
      let opening =
        let size, tall = headline ~avg name and gap = 36 in
        mk
          ("01-" ^ slug first.title ^ ".jpg")
          (Printf.sprintf
             {|<div class="col" style="gap:%dpx"><h1 class="head" style="font-size:%dpx;color:%s">%s</h1>%s</div>|}
             gap size t.accent (esc name)
             (page first (float_of_int (1060 - tall - gap))))
      in
      let shown = List.filteri (fun i _ -> i < 5) shots in
      let n = List.length shown in
      let tiles =
        mk "02-documents.jpg"
          (Printf.sprintf
             {|<div class="col"><div class="cap">%s</div><div class="row">%s</div></div>|}
             (esc (Wording.count w (List.length shots)))
             (String.concat ""
                (List.map
                   (fun (s : shot) ->
                     (* The tiles share the width, gaps included, and leave room for the caption. *)
                     let h =
                       Float.min 780.
                         ((1380. -. (34. *. float_of_int (n - 1))) /. float_of_int n *. s.ratio)
                     in
                     Printf.sprintf
                       {|<div class="tile" style="max-width:%.0fpx">%s<span>%s</span></div>|}
                       (h /. s.ratio) (page s h) (esc s.title))
                   shown)))
      in
      let each =
        List.filteri (fun i _ -> i < max_images - 3) rest
        |> List.mapi (fun i (s : shot) ->
            mk
              (Printf.sprintf "%02d-%s.jpg" (i + 3) (slug s.title))
              (Printf.sprintf {|<div class="col">%s<div class="cap">%s</div></div>|} (page s 930.)
                 (esc s.title)))
      in
      let works =
        mk
          (Printf.sprintf "%02d-works-with.jpg" (List.length each + 3))
          (Printf.sprintf
             {|<div class="col"><div class="cap">%s</div><div class="works"><div>Word%s</div><div>Google Docs%s</div><div>Pages%s</div><div>LibreOffice%s</div></div><div class="cap">%s<br>%s</div></div>|}
             (esc w.works_with) tick tick tick tick
             (esc
                (Wording.fill w.editions
                   (String.concat " \xc2\xb7 "
                      (List.map
                         (fun (e : Edition.t) ->
                           String.uppercase_ascii e.lang ^ " " ^ e.paper.label)
                         editions))))
             (esc w.fonts_included))
      in
      (opening :: tiles :: each) @ [ works ]

(* ── Painting, each page once per process ── *)

let painted_n = Atomic.make 0
let painted () = Atomic.get painted_n

(* By the page, what it loads and what paints it: the encoder's identity changes with the native
   archive. *)
let key p =
  Digest.string
    (String.concat "\x00"
       ([
          p.html;
          Lfm_native.Image.encoder ();
          string_of_int width;
          string_of_int height;
          Printf.sprintf "%g" scale;
          string_of_int max_bytes;
        ]
       @ List.map (fun (f : Lfm_native.Style.file) -> f.url ^ "=" ^ Digest.string f.data) p.files))

let memo : (Digest.t, string) Hashtbl.t = Hashtbl.create 64
let lock = Mutex.create ()

let paint plans =
  let keyed = List.map (fun p -> (p, key p)) plans in
  let missing =
    List.filter (fun (_, k) -> Mutex.protect lock (fun () -> not (Hashtbl.mem memo k))) keyed
  in
  let files = List.sort_uniq compare (List.concat_map (fun ((p : plan), _) -> p.files) missing) in
  let fresh =
    if missing = [] then Ok ()
    else
      match
        Lfm_native.Paint.frames
          ~options:
            {
              Lfm_native.Paint.default with
              frames = false;
              full = true;
              scale;
              scripts = false;
              format = `Jpeg;
              limit = max_bytes;
            }
          ~files
          (List.map
             (fun ((p : plan), k) -> (k, { Lfm_native.Paint.html = p.html; base; width; height }))
             missing)
      with
      | Error e -> Error e
      | Ok painted -> (
          match
            List.find_map
              (fun (_, r) -> Result.fold ~ok:(fun _ -> None) ~error:Option.some r)
              painted
          with
          | Some e -> Error e
          | None ->
              List.iter
                (fun (k, r) ->
                  match r with
                  | Ok (fr : Lfm_native.Paint.frames) ->
                      Option.iter
                        (fun (full : Lfm_native.Paint.full) ->
                          Atomic.incr painted_n;
                          Mutex.protect lock (fun () ->
                              if Hashtbl.length memo > 256 then Hashtbl.reset memo;
                              Hashtbl.replace memo k full.image))
                        fr.full
                  | Error _ -> ())
                painted;
              Ok ())
  in
  Result.bind fresh (fun () ->
      let found =
        List.map
          (fun ((p : plan), k) -> (p.file, Mutex.protect lock (fun () -> Hashtbl.find_opt memo k)))
          keyed
      in
      match List.find_opt (fun (_, j) -> j = None) found with
      | Some (file, _) -> Error (file ^ " was not painted")
      | None -> Ok (List.map (fun (name, j) -> { name; jpeg = Option.get j }) found))

(* ── Tests ── *)

let%fixture dir = "testdata/deliver"
let%fixture fonts () = fst (Fonts.load ~dir ~shown:dir)
let%fixture theme () = { T.base with text = "Lora"; heading = "Lora"; accent = "#2F4A6D" }

let%fixture editions () =
  [ Edition.make ~lang:"en" Lfm_office.Paper.letter; Edition.make ~lang:"en" Lfm_office.Paper.a4 ]

let%fixture shot ?(jpeg = "\xff\xd8 page") title = { title; jpeg; ratio = 297. /. 210. }

let%test
    "the images in shop order: the first document under the name, all, each further, works with" =
  let ps =
    plan ~lang:"en" ~name:"Allotment Society Kit" ~theme:(theme ()) ~fonts:(fonts ())
      ~editions:(editions ())
      [ shot "Invoice"; shot ~jpeg:"b" "Meeting Minutes"; shot ~jpeg:"c" "Plot Agreement" ]
  in
  let has s sub = Lfm_base.Text.contains s sub in
  List.map (fun p -> p.file) ps
  = [
      "01-invoice.jpg";
      "02-documents.jpg";
      "03-meeting-minutes.jpg";
      "04-plot-agreement.jpg";
      "05-works-with.jpg";
    ]
  && has (List.hd ps).html "Allotment Society Kit</h1>"
  && has (List.nth ps 1).html "3 documents"
  && has (List.nth ps 4).html ("Google Docs" ^ tick)
  && has (List.nth ps 4).html "Editions: EN US Letter \xc2\xb7 EN A4<br>Fonts included"
  && has (List.hd ps).html {|font-family:"Lora";font-weight:400|}
  && plan ~lang:"de" ~name:"x" ~theme:(theme ()) ~fonts:(fonts ()) ~editions:(editions ()) [] = []
  && has
       (List.nth
          (plan ~lang:"de" ~name:"x" ~theme:(theme ()) ~fonts:(fonts ()) ~editions:(editions ())
             [ shot "A" ])
          2)
         .html
       "Läuft mit"
  (* No character a machine's fonts would have to supply. *)
  && List.for_all (fun p -> not (has p.html "\xe2\x9c\x93")) ps

let%test "twenty images at most, the works-with image last" =
  let ps =
    plan ~lang:"en" ~name:"Kit" ~theme:(theme ()) ~fonts:(fonts ()) ~editions:(editions ())
      (List.init 30 (fun k -> shot ~jpeg:(string_of_int k) (Printf.sprintf "Doc %d" k)))
  in
  List.length ps = max_images && (List.nth ps 19).file = "20-works-with.jpg"

(* JPEG dimensions from the SOF0 or SOF2 marker. *)
let%fixture jpeg_size s =
  let n = String.length s in
  let rec go i =
    if i + 9 >= n then None
    else if s.[i] = '\xff' && (s.[i + 1] = '\xc0' || s.[i + 1] = '\xc2') then
      Some
        ( (Char.code s.[i + 7] lsl 8) + Char.code s.[i + 8],
          (Char.code s.[i + 5] lsl 8) + Char.code s.[i + 6] )
    else go (i + 1)
  in
  go 2

let%test
    "every image is 3000 × 2250 from a printed first page, painted once per process, the same \
     bytes twice [budget 2500ms: a guide printed and rendered, four 3000 × 2250 images painted \
     twice]" =
  let i =
    {
      Start.name = "Allotment Society Kit";
      seller = "";
      version = "";
      docs = [];
      theme = theme ();
      fonts = fonts ();
    }
  in
  let e = Edition.make ~lang:"en" Lfm_office.Paper.a4 in
  match
    Start.print ~dir ~slug:"kit" i [ (e, [ { Start.key = "invoice"; title = "Invoice" } ]) ]
  with
  | Error e ->
      prerr_endline e;
      false
  | Ok [] | Ok (_ :: _ :: _) -> false
  | Ok [ g ] -> (
      match Lfm_native.Print.pages ~format:`Jpeg g.pdf with
      | Error e | (exception Failure e) ->
          prerr_endline e;
          false
      | Ok ([], _) -> false
      | Ok (first :: _, _) -> (
          let shots =
            [
              { title = "Invoice"; jpeg = first.image; ratio = 297. /. 210. };
              { title = "Minutes"; jpeg = first.image; ratio = 297. /. 210. };
            ]
          in
          let ps =
            plan ~lang:"en" ~name:"Allotment Society Kit" ~theme:(theme ()) ~fonts:(fonts ())
              ~editions:(editions ()) shots
          in
          let before = painted () in
          let a = paint ps and b = paint ps in
          let once = painted () - before in
          Mutex.protect lock (fun () -> Hashtbl.reset memo);
          match (a, b, paint ps) with
          | Ok a, Ok b, Ok c ->
              Sys.getenv_opt "LFM_KEEP_PICTURES"
              |> Option.iter (fun d ->
                  List.iter
                    (fun (im : image) ->
                      Lfm_base.Fs.write_atomic (Filename.concat d im.name) im.jpeg)
                    a);
              List.length a = 4
              && List.for_all
                   (fun (im : image) ->
                     jpeg_size im.jpeg = Some (3000, 2250) && String.length im.jpeg <= max_bytes)
                   a
              && once = 4
              && List.map (fun (im : image) -> im.jpeg) a = List.map (fun (im : image) -> im.jpeg) b
              && List.map (fun (im : image) -> im.jpeg) a = List.map (fun (im : image) -> im.jpeg) c
          | Error e, _, _ | _, Error e, _ | _, _, Error e ->
              prerr_endline e;
              false))
