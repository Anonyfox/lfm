let distance a b =
  let la = String.length a and lb = String.length b in
  let prev = Array.init (lb + 1) Fun.id and cur = Array.make (lb + 1) 0 in
  for i = 1 to la do
    cur.(0) <- i;
    for j = 1 to lb do
      let c = if a.[i - 1] = b.[j - 1] then 0 else 1 in
      cur.(j) <- min (min (prev.(j) + 1) (cur.(j - 1) + 1)) (prev.(j - 1) + c)
    done;
    Array.blit cur 0 prev 0 (lb + 1)
  done;
  prev.(lb)

let closest ?(max = 2) word candidates =
  List.fold_left
    (fun best c ->
      let d = distance word c in
      match best with
      | Some (_, bd) when bd <= d -> best
      | _ when d <= max -> Some (c, d)
      | _ -> best)
    None candidates
  |> Option.map fst

let%test "distances" =
  distance "titel" "title" = 2 && distance "" "abc" = 3 && distance "same" "same" = 0

let%test "closest within the limit only" =
  closest "jsno" [ "json"; "origin" ] = Some "json" && closest "xyz" [ "json" ] = None
