(* Only the dev event loop mutates these tables. A finding keeps the actual writes,
   not a copy of the owners: a late tool name can still settle a shell overlap. *)
open Lfm_base
module W = Windows
module S = Set.Make (String)

(* Reused page results keep the very same diagnostics and source excerpts. *)
module Known = Hashtbl.Make (struct
  type t = Diagnostic.t

  let equal a b = a == b || a = b
  let hash d = Hashtbl.hash (d.Diagnostic.message, d.location)
end)

type finding = {
  d : Diagnostic.t;
  key : string;
  pages : string list;
  causes : W.change list;
  born : int;
}

type t = { findings : finding list; known : finding Known.t; index : (string, finding) Hashtbl.t }

let empty = { findings = []; known = Known.create 0; index = Hashtbl.create 0 }
let mem t key = Hashtbl.mem t.index key
let all t = t.findings

let depends (d : Diagnostic.t) pages (change, affected) =
  Option.fold ~none:false ~some:(fun (l : Diagnostic.location) -> l.file = W.file change) d.location
  || List.exists (fun p -> S.mem p affected) pages

let related previous graph d =
  match previous with
  | None -> Impact.related graph d
  | Some old -> List.sort_uniq compare (Impact.related old d @ Impact.related graph d)

let assign ~born key d pages changes =
  let causes =
    List.filter_map (fun ((c, _) as item) -> if depends d pages item then Some c else None) changes
  in
  { d; key; pages; causes; born }

let update t ~previous graph ~born changes findings =
  let index = Hashtbl.create (List.length t.findings) in
  let identify = Feedback.identify () in
  let changed = List.map (fun (w, _) -> W.file w) changes in
  let known = Known.create (List.length t.findings) in
  let make d =
    let key = identify d in
    let f =
      match Hashtbl.find_opt t.index key with
      | Some f -> if f.d == d then f else { f with d }
      | None -> assign ~born key d (related previous graph d) changes
    in
    f
  in
  let one d =
    let f =
      match Known.find_opt t.known d with
      | Some f
        when f.d == d
             || not
                  (Option.fold ~none:false
                     ~some:(fun (l : Diagnostic.location) -> List.mem l.file changed)
                     d.location) ->
          f
      | _ -> make d
    in
    Known.replace known d f;
    Hashtbl.replace index f.key f;
    f
  in
  { findings = List.map one findings; known; index }

let label id =
  match String.rindex_opt id '-' with
  | Some i when String.length id >= i + 5 -> String.sub id 0 i ^ " " ^ String.sub id (i + 1) 4
  | _ -> id

let authors changes =
  match List.concat_map W.owners changes |> List.sort_uniq compare with
  | [] -> "person"
  | ids -> String.concat ", " (List.map label ids)

let by t d = match Known.find_opt t.known d with Some f -> authors f.causes | None -> "person"
let pages t d = match Known.find_opt t.known d with Some f -> f.pages | None -> []
