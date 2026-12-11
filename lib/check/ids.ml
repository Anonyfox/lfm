open Lfm_base

type seen = (string, unit) Hashtbl.t

let seen () = Hashtbl.create 64
let space c = c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\012'
let short s = if String.length s > 60 then String.sub s 0 60 ^ "…" else s

let add seen id =
  if id = "" || String.exists space id then
    Some
      ( Printf.sprintf "The id %s is empty or contains spaces." (Text.quote (short id)),
        "Use a non-empty id without spaces." )
  else if Hashtbl.mem seen id then
    Some
      ( Printf.sprintf "The id %s is used more than once." (Text.quote (short id)),
        "Give each element its own id, and update the references to it." )
  else (
    Hashtbl.replace seen id ();
    None)

let finds ids f = Hashtbl.mem ids f || Hashtbl.mem ids (Href.percent_decode f)
let has = finds

let%test "an id is judged once: empty, spaced and repeated ids are named; fragments decode" =
  let s = seen () in
  add s "a" = None
  && Option.is_some (add s "a")
  && Option.is_some (add s "")
  && Option.is_some (add s "a b")
  && add s "café" = None
  && has s "caf%C3%A9" && has s "a"
  && not (has s "b")
