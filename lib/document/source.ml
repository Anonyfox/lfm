module M = Lfm_lang.Markdown

type t = {
  key : string;
  lang : string;
  file : string;
  title : string;
  pages : int;
  ceremonial : bool;
  cover : bool;
  header : string;
  footer : string;
  blocks : M.block list;
}

(* Every block nested in [b], not [b] itself. *)
let rec walk_inside f (b : M.block) =
  match b.kind with
  | Box bs ->
      List.iter
        (fun x ->
          f x;
          walk_inside f x)
        bs
  | Columns { cols; _ } ->
      List.iter
        (List.iter (fun x ->
             f x;
             walk_inside f x))
        cols
  | _ -> ()

let directives = [ "title"; "columns"; "form"; "signature"; "center" ]

let read ~key ~lang ~file text =
  let settings, blocks, found = M.read ~lang ~directives text in
  let problems = ref (List.rev found) in
  let add line message hint = problems := { M.line; message; hint } :: !problems in
  let doc =
    ref
      {
        key;
        lang;
        file;
        title = "";
        pages = 0;
        ceremonial = false;
        cover = false;
        header = "";
        footer = "";
        blocks = [];
      }
  in
  List.iter
    (fun (s : M.setting) ->
      match s.key with
      | "title" -> doc := { !doc with title = s.value }
      | "pages" -> (
          match int_of_string_opt s.value with
          | Some n when n >= 1 && n <= 500 -> doc := { !doc with pages = n }
          | _ ->
              add s.line
                (Printf.sprintf "pages %s is not a page count." (Lfm_base.Text.quote s.value))
                "Give the exact pages the document prints on, such as 1, or leave pages out when \
                 it may grow.")
      | "kind" -> (
          match s.value with
          | "ceremonial" -> doc := { !doc with ceremonial = true }
          | "flow" | "" -> ()
          | "slides" ->
              add s.line "Slide decks are their own deliverable."
                "Move the deck to deliverables/deck; 'lfm skills deck' shows how."
          | v ->
              add s.line
                (Printf.sprintf "kind %s is unknown." (Lfm_base.Text.quote v))
                "Use flow (the default) or ceremonial for programs, invitations and certificates, \
                 which may center their text.")
      | "cover" -> doc := { !doc with cover = s.value = "true" || s.value = "yes" }
      | "header" -> doc := { !doc with header = s.value }
      | "footer" -> doc := { !doc with footer = s.value }
      | k ->
          add s.line
            (Printf.sprintf "Front matter key %s is unknown." (Lfm_base.Text.quote k))
            "Use title, pages, kind, cover, header or footer.")
    settings;
  if !doc.title = "" then
    add 1 "The document has no title."
      "Start the file with front matter: ---, title: Invoice, ---. The title names the file in \
       every app.";
  (* Centering is ceremonial; there the title and subtitle center by themselves. A centered block
     at any depth outside a ceremonial document is reported once. *)
  let rec centered (b : M.block) =
    b.center
    ||
    match b.kind with
    | Box bs -> List.exists centered bs
    | Columns { cols; _ } -> List.exists (List.exists centered) cols
    | _ -> false
  in
  (if not !doc.ceremonial then
     match List.find_opt centered blocks with
     | Some b ->
         add b.line "Centered text is for ceremonial documents only."
           "Set kind: ceremonial in the front matter for programs, invitations and certificates; \
            running documents read better left-aligned."
     | None -> ());
  (* A page starts between top-level blocks only: Word ignores a break inside a table cell, which
     is what boxes and columns are. *)
  List.iter
    (fun (b : M.block) ->
      match b.kind with
      | Box _ | Columns _ ->
          walk_inside
            (fun (x : M.block) ->
              if x.kind = M.Page_break then
                add x.line "A page break inside a box or columns starts no page."
                  "Put the --- line after the box or the columns.")
            b
      | _ -> ())
    blocks;
  let blocks =
    if !doc.ceremonial then
      List.map
        (fun (b : M.block) ->
          match b.kind with Title _ | Subtitle _ -> { b with center = true } | _ -> b)
        blocks
    else blocks
  in
  let sorted =
    List.stable_sort (fun (a : M.problem) b -> compare a.line b.line) (List.rev !problems)
  in
  ({ !doc with blocks }, sorted)

(* The footer a document prints: none when asked, as written, none on a one-page document, else
   the page of the pages. *)
let footer_text d =
  if d.footer = "none" then ""
  else if d.footer <> "" then d.footer
  else if d.pages = 1 then ""
  else "{page} / {pages}"

let rec walk f (blocks : M.block list) =
  List.iter
    (fun (b : M.block) ->
      f b;
      match b.kind with
      | Box bs -> walk f bs
      | Columns { cols; _ } -> List.iter (walk f) cols
      | _ -> ())
    blocks

(* Every text a buyer reads in a block, with its line: paragraphs, headings, items, cells, labels
   and values, image alt text. *)
let texts d =
  let out = ref [] in
  let put line runs =
    let t = M.plain runs in
    if String.trim t <> "" then out := (line, t) :: !out
  in
  walk
    (fun (b : M.block) ->
      match b.kind with
      | Para r | Heading (_, r) | Title r | Subtitle r -> put b.line r
      | List { items; _ } -> List.iter (fun (i : M.item) -> put b.line i.inlines) items
      | Table t ->
          List.iter (put b.line) t.head;
          List.iter (List.iter (put b.line)) t.rows
      | Form fs | Signature fs ->
          List.iter
            (fun (f : M.field) ->
              put b.line f.label;
              put b.line f.value)
            fs
      | Image { alt; _ } -> if String.trim alt <> "" then out := (b.line, alt) :: !out
      | Page_break | Ornament | Box _ | Columns _ -> ())
    d.blocks;
  List.rev !out

let fields d =
  let n = ref 0 in
  let count runs = List.iter (fun (r : M.inline) -> if r.fill then incr n) runs in
  walk
    (fun (b : M.block) ->
      match b.kind with
      | Para r | Heading (_, r) | Title r | Subtitle r -> count r
      | List { items; _ } -> List.iter (fun (i : M.item) -> count i.inlines) items
      | Table t ->
          List.iter count t.head;
          List.iter (List.iter count) t.rows
      | Form fs | Signature fs ->
          List.iter
            (fun (f : M.field) ->
              count f.label;
              count f.value)
            fs
      | _ -> ())
    d.blocks;
  (* A field in the header counts too: the buyer replaces it on every page. *)
  !n + if String.length d.header > 4 && Lfm_base.Text.contains d.header "==" then 1 else 0

let%fixture src body = "---\ntitle: Plot Fee Invoice\npages: 1\n---\n" ^ body

let%test "front matter sets the document; problems keep their lines" =
  let d, ps = read ~key:"invoice" ~lang:"en" ~file:"en/invoice.md" (src "Due ==1 May==.\n") in
  ps = [] && d.title = "Plot Fee Invoice" && d.pages = 1
  && fields d = 1
  && footer_text d = ""
  &&
  let _, ps =
    read ~key:"x" ~lang:"en" ~file:"x.md"
      "---\npages: 600\nkind: slides\nfoo: bar\n---\n::: center\nHi\n:::\n"
  in
  List.map (fun (p : M.problem) -> (p.line, p.message)) ps
  = [
      (1, "The document has no title.");
      (2, "pages \"600\" is not a page count.");
      (3, "Slide decks are their own deliverable.");
      (4, "Front matter key \"foo\" is unknown.");
      (7, "Centered text is for ceremonial documents only.");
    ]

let%test "a ceremonial document centers its title; a centered block in columns is still found" =
  let d, ps =
    read ~key:"p" ~lang:"en" ~file:"p.md"
      "---\ntitle: Program\nkind: ceremonial\n---\n::: title\nSummer Show\n:::\n"
  in
  let _, nested =
    read ~key:"q" ~lang:"en" ~file:"q.md"
      "---\ntitle: Q\n---\n::: columns\n::: center\nA\n:::\n+++\nB\n:::\n"
  in
  ps = []
  && List.for_all (fun (b : M.block) -> b.center) d.blocks
  && List.exists
       (fun (p : M.problem) -> p.message = "Centered text is for ceremonial documents only.")
       nested
