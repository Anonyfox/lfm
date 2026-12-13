(* Game-show and quiz brands whose owners enforce their marks: Go lfm's list, exactly. *)
open Lfm_base

let brands =
  [
    "jeopardy";
    "family feud";
    "wheel of fortune";
    "kahoot";
    "who wants to be a millionaire";
    "wer wird millionär";
    "pictionary";
    "scrabble";
    "monopoly";
    "trivial pursuit";
    "bingo blitz";
    "price is right";
  ]

let find s =
  let low = Utf8.lowercase s in
  (* Lowercasing that changes a length (rare letters) loses the offsets: quote the lowercase. *)
  let shown = if String.length low = String.length s then s else low in
  let n = String.length low in
  let rec scan i =
    if i >= n then None
    else
      let hit =
        if i > 0 && Utf8.word_at low (Utf8.prev low i) then None
        else
          List.find_opt
            (fun b -> Text.at low i b && not (Utf8.word_at low (i + String.length b)))
            brands
      in
      match hit with
      | Some b -> Some (String.sub shown i (String.length b))
      | None -> scan (i + snd (Utf8.decode low i))
  in
  scan 0

let%test "a brand matches in any case between word boundaries, as written" =
  find "Our KAHOOT-style night" = Some "KAHOOT"
  && find "Wer wird Millionär?" = Some "Wer wird Millionär"
  && find "Monopolys" = None
  && find "scrabbled" = None
  && find "the price is right" = Some "price is right"
  && find "Familyfeud" = None
