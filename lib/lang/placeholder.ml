(* Text left standing in for content. The copy rules build their patterns from these lists, the
   checkout rule reads links with them and the book's leak check reads chapters with them. *)

let filler = [ "lorem ipsum" ]
let unfinished = [ "todo"; "tbd"; "fixme" ]
let bracketed = [ "insert"; "add"; "your"; "placeholder"; "todo"; "tbd" ]
let in_links = [ "replace"; "todo"; "xxx"; "placeholder"; "changeme"; "your_" ]

(* A word right after a "[": the bracketed words, as whole words. *)
let opens_stand_in low i =
  List.exists
    (fun w ->
      let e = i + 1 + String.length w in
      Lfm_base.Text.at low (i + 1) w && (e >= String.length low || not (Split.is_word_at low e)))
    bracketed

let marked low =
  Lfm_base.Text.contains low "{{"
  ||
  let rec from k =
    match String.index_from_opt low k '[' with
    | None -> false
    | Some i -> opens_stand_in low i || from (i + 1)
  in
  from 0

let%test "a bracketed stand-in is a whole word after the bracket; a template's braces count" =
  marked "call [insert number] before noon."
  && marked "[todo]" && marked "hello {{ name }}" && marked "[your name"
  && (not (marked "see [address] and [additional notes]"))
  && (not (marked "a [link](x)"))
  && not (marked "")
