open Lfm_base

type t = {
  text : Sfnt.face option;
  head : Sfnt.face option;
  seen : (string * int, unit) Hashtbl.t;
  mutable found : (string * int * int) list;  (** family, code point, line; latest first *)
}

let create ~text ~heading =
  {
    text;
    head = (match heading with Some _ -> heading | None -> text);
    seen = Hashtbl.create 8;
    found = [];
  }

let scan t (role : Blocks.role) ~line s =
  match if role = Head then t.head else t.text with
  | None -> ()
  | Some (f : Sfnt.face) ->
      let i = ref 0 in
      while !i < String.length s do
        let c, n = Utf8.decode s !i in
        if
          c > 0x20 && Uchar.is_valid c
          && (not (Sfnt.covers f (Uchar.of_int c)))
          && not (Hashtbl.mem t.seen (f.family, c))
        then (
          Hashtbl.replace t.seen (f.family, c) ();
          t.found <- (f.family, c, line) :: t.found);
        i := !i + max 1 n
      done

let blocks t bs =
  Blocks.walk
    (Blocks.texts ~alt:false (fun line role runs ->
         scan t role ~line (Lfm_lang.Markdown.plain runs)))
    bs

let findings t ~rule ~at =
  List.rev_map
    (fun (fam, c, line) ->
      let b = Buffer.create 4 in
      Buffer.add_utf_8_uchar b (Uchar.of_int c);
      Rule.report rule ~at:(at line)
        (Printf.sprintf "%s does not draw %s (U+%04X)." fam (Text.quote (Buffer.contents b)) c)
        ~fix:
          "Readers see another font fill it in; write it differently or pick a family that has it.")
    t.found
