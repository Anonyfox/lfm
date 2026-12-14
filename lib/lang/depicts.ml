type subject = Person | Product | Place

let name = function Person -> "a person" | Product -> "the product" | Place -> "a place"

(* Each subject's words: exact ones in a table, stems (an entry ending in * ) in a list. *)
let load file =
  match List.assoc_opt file Depicts_data.files with
  | None -> invalid_arg ("Depicts: no data/depicts/" ^ file ^ ".txt")
  | Some text ->
      let exact = Hashtbl.create 256 and stems = ref [] in
      List.iter
        (fun l ->
          let l = String.trim l in
          if l = "" || l.[0] = '#' then ()
          else if String.ends_with ~suffix:"*" l then
            stems := String.sub l 0 (String.length l - 1) :: !stems
          else Hashtbl.replace exact l ())
        (String.split_on_char '\n' text);
      (exact, !stems)

(* Loaded at start-up: every domain reads it, none writes it. *)
let subjects =
  List.map
    (fun (s, f) -> (s, load f))
    [ (Person, "people"); (Product, "product"); (Place, "places") ]

let find text =
  let words = Split.words (Split.normalise text) in
  List.find_map
    (fun (subject, (exact, stems)) ->
      List.find_map
        (fun w ->
          if Hashtbl.mem exact w || List.exists (fun s -> String.starts_with ~prefix:s w) stems then
            Some (subject, w)
          else None)
        words)
    subjects

let%test "people, the product and places in several languages; ordinary words of others are none" =
  find "Nurse checking the rota at 4am" = Some (Person, "nurse")
  && find "Die Gründerin in ihrer Werkstatt" = Some (Person, "gründerin")
  && find "Notre boulangerie, rue Oberkampf" = Some (Place, "boulangerie")
  && find "El producto en la mesa" = Some (Product, "producto")
  && find "Abstract shapes in amber light" = None
  && find "Una vista para todos, via the kind of night" = None
  && find "" = None
