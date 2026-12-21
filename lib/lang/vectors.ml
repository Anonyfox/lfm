let dim = 64

let attribution =
  "word vectors: fastText aligned vectors by Joulin, Bojanowski, Mikolov, Jégou and Grave (2018), \
   CC BY-SA 3.0 https://creativecommons.org/licenses/by-sa/3.0/, reduced to 64 dimensions and \
   quantized by lfm"

type table = { index : Lexicon.t; codes : string; offset : int; scale : float }

let parse data =
  let nl = String.index data '\n' in
  match String.split_on_char ' ' (String.sub data 0 nl) with
  | [ "LFMV1"; d; n; scale ] ->
      assert (int_of_string d = dim);
      let n = int_of_string n and scale = float_of_string scale in
      let index = Lexicon.create ~words:n data in
      let pos = ref (nl + 1) in
      for i = 0 to n - 1 do
        let e = String.index_from data !pos '\n' in
        Lexicon.add index ~keep:`Last !pos (e - !pos) i;
        pos := e + 1
      done;
      (* The word list ends with an empty line. *)
      { index; codes = data; offset = !pos + 1; scale }
  | _ -> failwith "vectors: not an LFMV1 file"

let table = Once.table (fun lang -> Option.map parse (List.assoc_opt lang Vectors_data.files))

let%fixture row t i =
  Array.init dim (fun j ->
      float_of_int (Char.code t.codes.[t.offset + (i * dim) + j] - 128) /. t.scale)

(* A word's vector, looked up as Freq normalises. *)
let%fixture word ~lang w =
  match table lang with
  | None -> None
  | Some t -> (
      match Lexicon.find t.index (Freq.normalise w) with -1 -> None | i -> Some (row t i))

let index ~lang w =
  match table lang with
  | None -> None
  | Some t -> ( match Lexicon.find t.index w with -1 -> None | i -> Some i)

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

(* vectors_stubs.c: the loops below, a call per vector instead of one per element. Their tests
   compare them with these. *)
external add2_c :
  string ->
  (int[@untagged]) ->
  (float[@unboxed]) ->
  (float[@unboxed]) ->
  float array ->
  float array ->
  unit = "lfm_vectors_add2_byte" "lfm_vectors_add2"
[@@noalloc]

external sumsq : float array -> (float[@unboxed]) = "lfm_vectors_sumsq_byte" "lfm_vectors_sumsq"
[@@noalloc]

let%fixture add2_ocaml codes base ka kb a b =
  for j = 0 to dim - 1 do
    let x = float_of_int (Char.code (String.unsafe_get codes (base + j)) - 128) in
    a.(j) <- Float.fma ka x a.(j);
    b.(j) <- Float.fma kb x b.(j)
  done

let%fixture sumsq_ocaml acc =
  let n = ref 0. in
  Array.iter (fun x -> n := Float.fma x x !n) acc;
  !n

let add2 ~lang a wa b wb i =
  match table lang with
  | None -> ()
  | Some t ->
      (* Two arrays of [dim] floats and a row inside the codes: what the C loop reads and writes. *)
      assert (
        Array.length a = dim
        && Array.length b = dim
        && i >= 0
        && t.offset + ((i + 1) * dim) <= String.length t.codes);
      add2_c t.codes (t.offset + (i * dim)) (wa /. t.scale) (wb /. t.scale) a b

let unit acc =
  let n = sumsq acc in
  if n = 0. then None
  else
    let n = sqrt n in
    Some (Array.map (fun x -> x /. n) acc)

let cosine a b =
  let s = ref 0. in
  for i = 0 to Array.length a - 1 do
    s := !s +. (a.(i) *. b.(i))
  done;
  !s

(* The meaning of a run of words, as Cohesion sums it: vectors weighted by rarity, summed and
   normalised; function words and pronouns left out. *)
let%fixture mean ~lang words =
  match table lang with
  | None -> None
  | Some t ->
      let acc = Array.make dim 0. and any = ref false in
      List.iter
        (fun w ->
          if not (Classes.mem ~lang Function w || Classes.mem ~lang Pronoun w) then
            match Lexicon.find t.index (Freq.normalise w) with
            | -1 -> ()
            | i ->
                let p = match Freq.zipf ~lang w with Some z -> 10. ** (z -. 9.) | None -> 1e-7 in
                let weight = 1e-4 /. (1e-4 +. p) in
                let v = row t i in
                any := true;
                Array.iteri (fun j x -> acc.(j) <- Float.fma weight x acc.(j)) v)
        words;
      if not !any then None
      else
        let norm = sqrt (cosine acc acc) in
        if norm = 0. then None else Some (Array.map (fun x -> x /. norm) acc)

(* ── Tests ── *)

let%test
    "every language's lexicon gives each word the row the hash table gave it [budget 300ms: eight \
     tables read both ways]" =
  List.for_all
    (fun (_, data) ->
      let t = parse data in
      let nl = String.index data '\n' in
      let n = int_of_string (List.nth (String.split_on_char ' ' (String.sub data 0 nl)) 2) in
      let h = Hashtbl.create n and pos = ref (nl + 1) in
      for i = 0 to n - 1 do
        let e = String.index_from data !pos '\n' in
        Hashtbl.replace h (String.sub data !pos (e - !pos)) i;
        pos := e + 1
      done;
      t.offset = !pos + 1
      && Lexicon.length t.index = Hashtbl.length h
      && Hashtbl.fold (fun w i ok -> ok && Lexicon.find t.index w = i) h true)
    Vectors_data.files

let%test "the C loops compute what the OCaml ones do, bit for bit" =
  let r = Random.State.make [| 7 |] in
  let codes = String.init (dim * 5) (fun _ -> Char.chr (Random.State.int r 256)) in
  let floats () = Array.init dim (fun _ -> Random.State.float r 2. -. 1.) in
  List.for_all
    (fun _ ->
      let a = floats () and b = floats () in
      let a', b' = (Array.copy a, Array.copy b) in
      let base = dim * Random.State.int r 5 in
      let ka = Random.State.float r 1e-3 and kb = Random.State.float r 1e-3 in
      add2_c codes base ka kb a b;
      add2_ocaml codes base ka kb a' b';
      let bits x = Array.map Int64.bits_of_float x in
      bits a = bits a'
      && bits b = bits b'
      && Int64.bits_of_float (sumsq a) = Int64.bits_of_float (sumsq_ocaml a))
    (List.init 200 Fun.id)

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
