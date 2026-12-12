let dim = 64

let attribution =
  "word vectors: fastText aligned vectors by Joulin, Bojanowski, Mikolov, Jégou and Grave (2018), \
   CC BY-SA 3.0 https://creativecommons.org/licenses/by-sa/3.0/, reduced to 64 dimensions and \
   quantized by lfm"

let languages = List.sort compare (List.map fst Vectors_data.files)

type table = { index : (string, int) Hashtbl.t; codes : string; offset : int; scale : float }

let unbase64 s =
  let value c =
    match c with
    | 'A' .. 'Z' -> Char.code c - 65
    | 'a' .. 'z' -> Char.code c - 71
    | '0' .. '9' -> Char.code c + 4
    | '+' -> 62
    | '/' -> 63
    | _ -> 0
  in
  let n = String.length s in
  let pad = if n >= 2 && s.[n - 2] = '=' then 2 else if n >= 1 && s.[n - 1] = '=' then 1 else 0 in
  let out = Bytes.create ((n / 4 * 3) - pad) in
  let len = Bytes.length out in
  let i = ref 0 and o = ref 0 in
  while !i < n do
    let v =
      (value s.[!i] lsl 18)
      lor (value s.[!i + 1] lsl 12)
      lor (value s.[!i + 2] lsl 6)
      lor value s.[!i + 3]
    in
    if !o < len then Bytes.set out !o (Char.chr ((v lsr 16) land 255));
    if !o + 1 < len then Bytes.set out (!o + 1) (Char.chr ((v lsr 8) land 255));
    if !o + 2 < len then Bytes.set out (!o + 2) (Char.chr (v land 255));
    i := !i + 4;
    o := !o + 3
  done;
  Bytes.unsafe_to_string out

let parse encoded =
  let data = unbase64 encoded in
  let nl = String.index data '\n' in
  match String.split_on_char ' ' (String.sub data 0 nl) with
  | [ "LFMV1"; d; n; scale ] ->
      assert (int_of_string d = dim);
      let n = int_of_string n and scale = float_of_string scale in
      let index = Hashtbl.create n in
      let pos = ref (nl + 1) in
      for i = 0 to n - 1 do
        let e = String.index_from data !pos '\n' in
        Hashtbl.replace index (String.sub data !pos (e - !pos)) i;
        pos := e + 1
      done;
      (* The word list ends with an empty line. *)
      { index; codes = data; offset = !pos + 1; scale }
  | _ -> failwith "vectors: not an LFMV1 file"

let table = Once.table (fun lang -> Option.map parse (List.assoc_opt lang Vectors_data.files))

let row t i =
  Array.init dim (fun j ->
      float_of_int (Char.code t.codes.[t.offset + (i * dim) + j] - 128) /. t.scale)

let word ~lang w =
  match table lang with
  | None -> None
  | Some t -> Option.map (row t) (Hashtbl.find_opt t.index (Freq.normalise w))

let index ~lang w = Option.bind (table lang) (fun t -> Hashtbl.find_opt t.index w)

let weight ~lang w =
  let p = match Freq.zipf_normal ~lang w with Some z -> 10. ** (z -. 9.) | None -> 1e-7 in
  1e-4 /. (1e-4 +. p)

let add ~lang acc i w =
  match table lang with
  | None -> ()
  | Some t ->
      let base = t.offset + (i * dim) and k = w /. t.scale in
      for j = 0 to dim - 1 do
        acc.(j) <-
          acc.(j) +. (k *. float_of_int (Char.code (String.unsafe_get t.codes (base + j)) - 128))
      done

let add2 ~lang a wa b wb i =
  match table lang with
  | None -> ()
  | Some t ->
      let base = t.offset + (i * dim) and ka = wa /. t.scale and kb = wb /. t.scale in
      for j = 0 to dim - 1 do
        let x = float_of_int (Char.code (String.unsafe_get t.codes (base + j)) - 128) in
        a.(j) <- a.(j) +. (ka *. x);
        b.(j) <- b.(j) +. (kb *. x)
      done

let unit acc =
  let n = ref 0. in
  Array.iter (fun x -> n := !n +. (x *. x)) acc;
  if !n = 0. then None
  else
    let n = sqrt !n in
    Some (Array.map (fun x -> x /. n) acc)

let cosine a b =
  let s = ref 0. in
  for i = 0 to Array.length a - 1 do
    s := !s +. (a.(i) *. b.(i))
  done;
  !s

let mean ~lang words =
  match table lang with
  | None -> None
  | Some t ->
      let acc = Array.make dim 0. and any = ref false in
      List.iter
        (fun w ->
          if not (Classes.mem ~lang Function w || Classes.mem ~lang Pronoun w) then
            match Hashtbl.find_opt t.index (Freq.normalise w) with
            | None -> ()
            | Some i ->
                let p = match Freq.zipf ~lang w with Some z -> 10. ** (z -. 9.) | None -> 1e-7 in
                let weight = 1e-4 /. (1e-4 +. p) in
                let v = row t i in
                any := true;
                Array.iteri (fun j x -> acc.(j) <- acc.(j) +. (weight *. x)) v)
        words;
      if not !any then None
      else
        let norm = sqrt (cosine acc acc) in
        if norm = 0. then None else Some (Array.map (fun x -> x /. norm) acc)

(* ── Tests ── *)

let%test "one space: a word near its translation, far from an unrelated word" =
  match (word ~lang:"en" "house", word ~lang:"de" "Haus", word ~lang:"de" "Hund") with
  | Some a, Some b, Some c -> cosine a b > 0.35 && cosine a b > cosine a c +. 0.2
  | _ -> false

let%test "a sentence's meaning: related sentences closer than unrelated ones" =
  let m s = Option.get (mean ~lang:"en" (Split.words s)) in
  let a = m "The baker took the bread out of the oven." in
  let b = m "The loaves smelled of crust and flour." in
  let c = m "The parliament voted on the new tax law." in
  cosine a b > cosine a c
