open Engine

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
