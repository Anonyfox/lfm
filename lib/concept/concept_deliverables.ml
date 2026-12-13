(* Deliverables (section 12): each product the page sells, planned like the page. *)
open Lfm_base
open Concept_rule
module C = Concept

let min_struck = 2

(* A block's product by its heading: "Printable" is printable, "Printable: first frost" the
   product in deliverables/printable-first-frost. *)
let id_of name =
  String.lowercase_ascii (String.trim name)
  |> String.map (fun c -> if c = ' ' || c = ':' then '-' else c)
  |> String.split_on_char '-'
  |> List.filter (( <> ) "")
  |> String.concat "-"

(* How a heading names a product: its kind capitalised, then its own name. *)
let title id =
  match String.index_opt id '-' with
  | None -> String.capitalize_ascii id
  | Some i ->
      String.capitalize_ascii (String.sub id 0 i)
      ^ ": "
      ^ String.sub id (i + 1) (String.length id - i - 1)

(* The ### blocks of the Deliverables section: each name (lowercased) with its line and lines. *)
let deliverable_blocks (s : C.section) =
  List.fold_left
    (fun acc (l : C.line) ->
      match Text.drop_prefix ~prefix:"### " l.text with
      | Some name -> (id_of name, l.n, []) :: acc
      | None -> ( match acc with (n, at, ls) :: rest -> (n, at, l :: ls) :: rest | [] -> acc))
    [] s.lines
  |> List.rev_map (fun (n, at, ls) -> (n, at, List.rev ls))

let arrow_struck = "\xe2\x86\x92 struck:"

(* A field of a deliverable block: [Label: value], with its line. *)
let block_field lines label =
  List.find_map
    (fun (l : C.line) ->
      Option.map (fun v -> (String.trim v, l.n)) (Text.drop_prefix ~prefix:(label ^ ":") l.text))
    lines

(* The art an [Art:] line decides: its source, by the first source word it names; "none" with a
   reason after it. *)
let art_of v =
  let v = String.lowercase_ascii v in
  let words =
    String.split_on_char ' '
      (String.map
         (fun c ->
           if c = ',' || c = ':' || c = '(' || c = ')' || c = '.' || c = ';' then ' ' else c)
         v)
  in
  if String.starts_with ~prefix:"none" v then
    if String.length (String.trim (String.sub v 4 (String.length v - 4))) >= 8 then Some No_art
    else None
  else
    List.find_map
      (function
        | "drawn" -> Some Drawn
        | "owner" | "owner's" -> Some Owner
        | "licensed" | "licence" | "license" -> Some Licensed
        | "generated" -> Some Generated
        | _ -> None)
      words

let arts (doc : C.t) =
  match C.find doc "Deliverables" with
  | None -> []
  | Some s ->
      List.filter_map
        (fun (name, _, lines) ->
          Option.bind (block_field lines "Art") (fun (v, _) ->
              Option.map (fun a -> (name, a)) (art_of v)))
        (deliverable_blocks s)

let deliverable_findings ~kinds ~page_file ~last (doc : C.t) =
  let found = ref [] in
  let add file line message fix = found := Rule.at deliverables file ~line message ~fix :: !found in
  (match (kinds, C.find doc "Deliverables") with
  | [], _ -> ()
  | _, None ->
      List.iter
        (fun k ->
          add page_file last
            (Printf.sprintf "The page sells a %s that concept.md does not plan." k)
            (Printf.sprintf
               "Add ## Deliverables after Copy with ### %s: Spark (cite a voice), Device, Art, \
                Better (cite research) and two struck obvious versions."
               (title k)))
        kinds
  | _, Some s ->
      let blocks = deliverable_blocks s in
      List.iter
        (fun k ->
          match List.find_opt (fun (n, _, _) -> n = k) blocks with
          | None ->
              add s.file s.line
                (Printf.sprintf "Deliverables plans no %s." (title k))
                (Printf.sprintf
                   "Add ### %s with its Spark, Device, Art, Better and struck versions." (title k))
          | Some (_, at, lines) ->
              let field label =
                List.find_map
                  (fun (l : C.line) ->
                    Option.map
                      (fun v -> (String.trim v, l.n))
                      (Text.drop_prefix ~prefix:(label ^ ":") l.text))
                  lines
              in
              (match field "Spark" with
              | Some (v, n) when C.ids v `Voice = [] ->
                  add s.file n "The Spark cites no voice."
                    "The organizing idea comes from a detail of the buyer's world: cite the voice \
                     it comes from."
              | Some _ -> ()
              | None ->
                  add s.file at
                    (Printf.sprintf "%s has no Spark." (title k))
                    "Spark: the one idea that organizes the product, from a detail a buyer named \
                     (cite the voice).");
              (match field "Device" with
              | Some (v, _) when String.length v >= 12 -> ()
              | Some (_, n) ->
                  add s.file n "The Device names no mark."
                    "Name the visual mark that recurs on every page, drawn from the Spark, so one \
                     page alone identifies the product."
              | None ->
                  add s.file at
                    (Printf.sprintf "%s has no Device." (title k))
                    "Device: the visual mark that recurs on every page, drawn from the Spark, so \
                     one page alone identifies the product.");
              (match field "Art" with
              | Some (v, _) when art_of v <> None -> ()
              | Some (_, n) ->
                  add s.file n "Art names no source."
                    "Say what the pictures are and where they come from: drawn (by you, as SVG or \
                     raster), the owner's, licensed (with the licence beside the files) or \
                     generated (with an image model); or none: and why the product needs none."
              | None ->
                  add s.file at
                    (Printf.sprintf "%s has no Art line." (title k))
                    "Art: what the pictures are and where they come from (drawn, the owner's, \
                     licensed or generated), or none: and why.");
              (match field "Better" with
              | Some (v, n) when C.citations v = [] ->
                  add s.file n "Better cites no research."
                    "Name what buyers miss in the products they have, citing their voices or the \
                     peers."
              | Some _ -> ()
              | None ->
                  add s.file at
                    (Printf.sprintf "%s has no Better line." (title k))
                    "Better: what buyers miss in the products they have now, cited.");
              let struck =
                List.filter
                  (fun (l : C.line) ->
                    String.starts_with ~prefix:"- " l.text
                    &&
                    match Text.find l.text arrow_struck with
                    | Some i ->
                        let r = i + String.length arrow_struck in
                        String.trim (String.sub l.text r (String.length l.text - r)) <> ""
                    | None -> false)
                  lines
              in
              if List.length struck < min_struck then
                add s.file at
                  (Printf.sprintf "%s strikes %d obvious versions; strike at least %d." (title k)
                     (List.length struck) min_struck)
                  "List the versions anyone would make first, each as - <version> \xe2\x86\x92 \
                   struck: <why>, before the one you build.")
        kinds);
  List.rev !found

let%test "a heading names a product by kind, or by kind and name as its folder does" =
  id_of "Printable" = "printable"
  && id_of "Printable: first frost" = "printable-first-frost"
  && id_of "printable-first-frost" = "printable-first-frost"
  && title "printable-first-frost" = "Printable: first-frost"
  && title "deck" = "Deck"
