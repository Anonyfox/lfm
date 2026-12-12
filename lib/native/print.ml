open Engine

type margins = { top : float; bottom : float; inner : float; outer : float }
type x1a = { pdf : string option; problems : string list; notes : string list }

type book = {
  pdf : string;
  pages : int;
  starts : (string * int) list;
  unlinked : string list;
  x1a : x1a option;
}

(* The PDF writer's book request (pdf.rs hands it to book.rs). *)
let book ?x1a ~html ~base ~lang ~title ~author ~size:(w, h) ~margins ~profile ~numbers () =
  let wr = Frame.writer ~size:(String.length html) () in
  let request =
    Frame.encode wr
      (`Assoc
         [
           ( "book",
             `Assoc
               ([
                  ("html_blob", Frame.blob wr html);
                  ("base", `String base);
                  ("lang", `String lang);
                  ("title", `String title);
                  ("author", `String author);
                  ("size", `List [ `Float w; `Float h ]);
                  ( "margins",
                    `Assoc
                      [
                        ("top", `Float margins.top);
                        ("bottom", `Float margins.bottom);
                        ("inner", `Float margins.inner);
                        ("outer", `Float margins.outer);
                      ] );
                  ( "profile",
                    `String (match profile with `Screen -> "screen" | `Paperback -> "paperback") );
                  ("numbers", `Bool numbers);
                ]
               @
               match x1a with
               | Some date -> [ ("x1a", `Assoc [ ("date", `String date) ]) ]
               | None -> []) );
         ])
  in
  call "the book's PDF writer" pdf_print request (fun v blob ->
      let start = function
        | `List [ `String id; `Int n ] -> (id, n)
        | _ -> malformed "a section's first page"
      in
      let strings k =
        List.map (function `String s -> s | _ -> malformed ("an entry of " ^ k)) (list k v)
      in
      {
        pdf = blob v "pdf_blob";
        pages = int "pages" v;
        starts = List.map start (list "starts" v);
        unlinked = strings "unlinked";
        x1a =
          (match (x1a, profile) with
          | Some _, `Paperback ->
              Some
                {
                  pdf =
                    (match opt "x1a_blob" v with
                    | Some _ -> Some (blob v "x1a_blob")
                    | None -> None);
                  problems = strings "x1a_problems";
                  notes = strings "x1a_notes";
                }
          | _ -> None);
      })

type input = {
  html : string;
  base : string;
  title : string;
  lang : string;
  author : string;
  subject : string;
  outline : (string * int) list;
  previews : int list;
}

type paper = { px : int * int; pt : float * float }

type printed = {
  pdf : string;
  pages : int;
  proof : float list;
  previews : (int * string) list;
  unlinked : string list;
}

let pdf ?(preview_scale = 2.) ~(files : Style.file list) ~paper docs =
  if docs = [] then Ok []
  else
    let size =
      List.fold_left (fun n (_, d) -> n + String.length d.html) 0 docs
      + List.fold_left (fun n (f : Style.file) -> n + String.length f.data) 0 files
    in
    let w = Frame.writer ~size () in
    let pw, ph = paper.px and tw, th = paper.pt in
    let request =
      Frame.encode w
        (`Assoc
           [
             ( "files",
               `List
                 (List.map
                    (fun (f : Style.file) ->
                      `Assoc [ ("url", `String f.url); ("data_blob", Frame.blob w f.data) ])
                    files) );
             ("paper_px", `List [ `Int pw; `Int ph ]);
             ("paper_pt", `List [ `Float tw; `Float th ]);
             ("preview_scale", `Float preview_scale);
             ( "docs",
               `List
                 (List.map
                    (fun (_, (d : input)) ->
                      `Assoc
                        [
                          ("html_blob", Frame.blob w d.html);
                          ("base", `String d.base);
                          ("title", `String d.title);
                          ("lang", `String d.lang);
                          ("author", `String d.author);
                          ("subject", `String d.subject);
                          ( "outline",
                            `List (List.map (fun (t, p) -> `List [ `String t; `Int p ]) d.outline)
                          );
                          ( "preview_pages",
                            `List (List.map (fun p -> `Int p) (List.sort_uniq compare d.previews))
                          );
                        ])
                    docs) );
           ])
    in
    call "the PDF writer" pdf_print request (fun v blob ->
        paired "docs" docs (list "docs" v)
        |> List.map (fun ((k, (d : input)), x) ->
            let preview_pages = List.sort_uniq compare d.previews in
            ( k,
              match opt_str "error" x with
              | Some e -> Error e
              | None ->
                  let share = function
                    | `Float f -> f
                    | `Int i -> float_of_int i
                    | _ -> malformed "a proof share"
                  in
                  Ok
                    {
                      pdf = blob x "pdf_blob";
                      pages = int "pages" x;
                      proof = List.map share (list "proof" x);
                      unlinked =
                        List.map
                          (function `String s -> s | _ -> malformed "an unlinked id")
                          (list "unlinked" x);
                      previews =
                        (let blobs =
                           List.map
                             (fun b -> blob (`Assoc [ ("b", b) ]) "b")
                             (list "preview_blobs" x)
                         in
                         if List.length blobs <> List.length preview_pages then
                           malformed "another number of page images than asked";
                         List.combine preview_pages blobs);
                    } )))

type page = { width : int; height : int; image : string }

let pages ?(scale = 1.) ?(sheets = false) ~format pdf =
  let w = Frame.writer ~size:(String.length pdf) () in
  let request =
    Frame.encode w
      (`Assoc
         [
           ("pdf_blob", Frame.blob w pdf);
           ("scale", `Float scale);
           ( "format",
             `String (match format with `Png -> "png" | `Jpeg -> "jpeg" | `Webp -> "webp") );
           ("quality", `Int 85);
           ("sheets", `Bool sheets);
         ])
  in
  call "the PDF renderer" pdf_pages request (fun v blob ->
      let of_list k =
        List.map
          (fun x -> { width = int "width" x; height = int "height" x; image = blob x "image_blob" })
          (list k v)
      in
      (of_list "pages", of_list "sheets"))

let%test
    "a document prints as a PDF of its sections, proven page by page [budget 300ms: two pages \
     printed and rendered back]" =
  let html =
    {|<!doctype html><html lang="en"><head><style>body{margin:0;font:14px sans-serif} body>section{width:210mm;height:297mm;padding:6.35mm}</style></head><body><section><h1>One</h1><a href="#two">Two</a></section><section id="two"><p>Two</p></section></body></html>|}
  in
  match
    pdf ~preview_scale:0.25 ~files:[]
      ~paper:{ px = (794, 1123); pt = (595.28, 841.89) }
      [
        ( (),
          {
            html;
            base = "https://x.dev/";
            title = "T";
            lang = "en";
            author = "";
            subject = "";
            outline = [ ("One", 0) ];
            previews = [ 1 ];
          } );
      ]
  with
  | Ok [ ((), Ok p) ] ->
      p.pages = 2
      && String.starts_with ~prefix:"%PDF-" p.pdf
      && List.for_all (fun s -> s < 0.01) p.proof
      && List.map fst p.previews = [ 1 ]
      && List.for_all (fun (_, j) -> String.length j > 100 && j.[0] = '\xff') p.previews
  | _ -> false

(* ── Books ── *)

(* [n] words of prose, the same on every run; [seed] varies where the sentence starts. *)
let%fixture prose n seed =
  let words =
    [|
      "the";
      "quiet";
      "river";
      "carried";
      "stories";
      "past";
      "every";
      "village";
      "and";
      "nobody";
      "listened";
      "twice";
      "although";
      "evenings";
      "were";
      "long";
    |]
  in
  String.concat " " (List.init n (fun k -> words.(((k * 7) + seed) mod Array.length words)))

(* A chapter of [words] words in paragraphs of 90 to 150, with a heading. *)
let%fixture chapter ?(cls = "chapter") id words =
  let rec paras left k =
    if left <= 0 then []
    else
      let n = min left (90 + (k * 13 mod 61)) in
      Printf.sprintf "<p>%s.</p>" (prose n k) :: paras (left - n) (k + 1)
  in
  Printf.sprintf {|<section id="%s" class="%s"><h1>Chapter %s</h1>%s</section>|} id cls id
    (String.concat "" (paras words 0))

let%fixture bound ?(profile = `Screen) sections =
  book
    ~html:
      ({|<!doctype html><html lang="en"><head><style>body{margin:0;font:11pt/1.4 serif} h1{font-size:20pt;margin:0 0 1em} p{margin:0;text-indent:1.5em;text-align:justify}</style></head><body>|}
     ^ String.concat "" sections ^ "</body></html>")
    ~base:(Sys.getcwd ()) ~lang:"en" ~title:"A book" ~author:"Fox" ~size:(396., 612.)
    ~margins:{ top = 54.; bottom = 54.; inner = 54.; outer = 40. }
    ~profile ~numbers:true ()

let%test
    "a long section flows over pages, and every section starts its own [budget 200ms: a 3 000-word \
     chapter laid out and written]" =
  match bound [ chapter "one" 3000; {|<section id="end"><p>The end.</p></section>|} ] with
  | Ok b ->
      String.starts_with ~prefix:"%PDF-" b.pdf
      (* About 330 words a page at this size. *)
      && b.pages >= 8
      && b.pages <= 14
      && b.starts = [ ("one", 1); ("end", b.pages) ]
      && b.unlinked = []
  | Error _ -> false

let%test
    "a paperback opens chapters on right-hand pages and ends on an even count; a screen PDF needs \
     no blanks [budget 200ms: two books]" =
  let sections =
    [
      {|<section id="title" class="nonumber"><h1>A book</h1><p><a href="#two">Two</a></p></section>|};
      chapter "one" 400;
      chapter "two" 400;
    ]
  in
  match (bound ~profile:`Paperback sections, bound sections) with
  | Ok paper, Ok screen ->
      (* Title 1, blank 2, chapter one 3 and 4, chapter two 5 and 6. *)
      paper.starts = [ ("title", 1); ("one", 3); ("two", 5) ]
      && paper.pages = 6
      && screen.starts = [ ("title", 1); ("one", 2); ("two", 4) ]
      && screen.pages = 5
  | _ -> false

let%test "section ids name their first pages, the same on a second call [budget 200ms: two books]" =
  let sections = [ chapter "a" 900; chapter "b" 50; chapter ~cls:"" "c" 700 ] in
  match (bound ~profile:`Paperback sections, bound ~profile:`Paperback sections) with
  | Ok first, Ok again ->
      (match first.starts with
        | [ ("a", 1); ("b", b); ("c", c) ] ->
            (* b is a chapter: it opens on an odd page; c is not, and follows b at once. *)
            b mod 2 = 1 && c = b + 1
        | _ -> false)
      && first.starts = again.starts && first.pdf = again.pdf
  | _ -> false

let%test
    "a paperback asked for IngramSpark's interior gets it from the same pages, PDF/X-1a and \
     checked; a screen PDF never does [budget 200ms: two books, one replayed twice]" =
  let sections = [ chapter "one" 600; chapter "two" 300 ] in
  let paper x1a =
    book ?x1a
      ~html:
        ({|<!doctype html><html lang="en"><head><style>body{margin:0;font:11pt/1.4 serif}</style></head><body>|}
       ^ String.concat "" sections ^ "</body></html>")
      ~base:(Sys.getcwd ()) ~lang:"en" ~title:"A book" ~author:"Fox" ~size:(396., 612.)
      ~margins:{ top = 54.; bottom = 54.; inner = 54.; outer = 40. }
      ~profile:`Paperback ~numbers:true ()
  in
  match (paper (Some "2026-12-12T10:30:00Z"), paper None) with
  | Ok with_x1a, Ok plain -> (
      plain.x1a = None && with_x1a.pdf = plain.pdf
      &&
      match with_x1a.x1a with
      | Some { pdf = Some pdf; problems = []; notes = [] } ->
          String.starts_with ~prefix:"%PDF-1.3" pdf
          && Lfm_base.Text.contains pdf "/GTS_PDFXConformance(PDF/X-1a:2001)"
      | _ -> false)
  | _ -> false

(* The paginator's budget (design 6.6): a 200-page book well under 300 ms. Twenty chapters of
   3 000 words, laid out once, cut, and written with tags, outline and numbers. *)
let%test "a 60 000-word book prints in a fraction of a second [budget 300ms: about 200 pages]" =
  match bound (List.init 20 (fun k -> chapter (string_of_int k) 3000)) with
  | Ok b -> b.pages >= 180 && b.pages <= 260 && List.length b.starts = 20
  | Error _ -> false
