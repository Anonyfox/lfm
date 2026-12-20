open Lfm_base

let rule =
  Rule.define "layout.glyphs" ~severity:Severity.Warning
    "Every character is drawn in the font its element names."
    ~help:
      "Warns when text uses characters its first font-family (one the page or printable ships a \
       font file for with @font-face; local() fonts are the visitor's own) has no glyph for at the \
       weight and style in use, such as umlauts, quotes, currency signs or arrows outside a subset \
       or its unicode-range. Browsers and the printer then draw those characters in the next font \
       of the list or a system font: letters of another shape and weight in the middle of a word. \
       Use a font file or subset that covers the characters, widen the face's unicode-range, or \
       set the characters in a face that has them."

type group = { first : string; drawn : string; els : int list; chars : string }

(* Each character of a string, as its own UTF-8 string. *)
let chars_of s =
  let rec go i acc =
    if i >= String.length s then List.rev acc
    else
      let n = Uchar.utf_decode_length (String.get_utf_8_uchar s i) in
      go (i + n) (String.sub s i n :: acc)
  in
  go 0 []

let groups d glyphs =
  let by = Hashtbl.create 4 and order = ref [] in
  List.iter
    (fun (g : Lfm_native.Style.glyph) ->
      if g.el >= 0 && g.el < Dom.length d && not (Dom.reasoned d g.el) then begin
        let k = (g.first, g.drawn) in
        if not (Hashtbl.mem by k) then order := k :: !order;
        let els, chars = Option.value ~default:([], "") (Hashtbl.find_opt by k) in
        let chars =
          List.fold_left
            (fun acc u -> if Text.contains acc u then acc else acc ^ u)
            chars (chars_of g.chars)
        in
        Hashtbl.replace by k ((if List.mem g.el els then els else els @ [ g.el ]), chars)
      end)
    glyphs;
  List.rev_map
    (fun ((first, drawn) as k) ->
      let els, chars = Hashtbl.find by k in
      { first; drawn; els; chars })
    !order

let says g =
  Printf.sprintf "%s has no glyph for %s, so %s draws %s" g.first
    (String.concat " " (chars_of g.chars))
    (if g.drawn = "" then "another font" else g.drawn)
    (if Utf8.length g.chars = 1 then "it" else "them")

let fix =
  "Use a font file or subset that covers these characters, widen the face's unicode-range, or set \
   them in a face that has them."
