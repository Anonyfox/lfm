let table a b =
  let la = Array.length a and lb = Array.length b in
  let prev = Array.init (lb + 1) Fun.id and cur = Array.make (lb + 1) 0 in
  for i = 1 to la do
    cur.(0) <- i;
    for j = 1 to lb do
      let c = if a.(i - 1) = b.(j - 1) then 0 else 1 in
      cur.(j) <- min (min (prev.(j) + 1) (cur.(j - 1) + 1)) (prev.(j - 1) + c)
    done;
    Array.blit cur 0 prev 0 (lb + 1)
  done;
  prev.(lb)

(* Levenshtein over code points, so "é" is one edit, not two. *)
let%fixture distance a b = table (Utf8.code_points a) (Utf8.code_points b)

(* Words whose lengths differ by more than [max] are farther apart than that: no table is filled. *)
let closest ?(max = 2) word candidates =
  let w = Utf8.code_points word in
  List.fold_left
    (fun best c ->
      let c' = Utf8.code_points c in
      let d = if abs (Array.length w - Array.length c') > max then max + 1 else table w c' in
      match best with
      | Some (_, bd) when bd <= d -> best
      | _ when d <= max -> Some (c, d)
      | _ -> best)
    None candidates
  |> Option.map fst

let%test "distances" =
  distance "titel" "title" = 2
  && distance "" "abc" = 3
  && distance "same" "same" = 0
  && distance "caf\xc3\xa9" "cafe" = 1

let%test "closest within the limit only" =
  closest "jsno" [ "json"; "origin" ] = Some "json" && closest "xyz" [ "json" ] = None
