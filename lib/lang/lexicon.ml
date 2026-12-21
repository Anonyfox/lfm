(* Open addressing over one int array: a slot holds [off lsl 16 lor len], or [-1] when empty, and
   the value beside it. At most half full, so a probe mostly meets its word or an empty slot first. *)
type t = { data : string; mutable slots : int array; mutable values : int array; mutable n : int }

let empty = -1

let create ?(words = 512) data =
  let rec room r = if r >= 2 * words then r else room (2 * r) in
  let r = room 16 in
  { data; slots = Array.make r empty; values = Array.make r 0; n = 0 }

(* FNV-1a over the bytes, then a multiply so the low bits the mask keeps depend on every byte. *)
let hash s off len =
  let h = ref 0x0bf29ce484222325 in
  for i = off to off + len - 1 do
    h := !h lxor Char.code (String.unsafe_get s i) * 0x100000001b3
  done;
  let h = !h lxor (!h lsr 29) in
  (h * 0x1E3779B97F4A7C15) lsr 17

(* Top-level loops, not closures: a lookup allocates nothing. *)
let rec equal_from data off s i len =
  i = len
  || (String.unsafe_get data (off + i) = String.unsafe_get s i && equal_from data off s (i + 1) len)

let rec probe_range t off len mask i =
  let k = Array.unsafe_get t.slots i in
  if k = empty || (k land 0xffff = len && equal_range t.data (k lsr 16) off 0 len) then i
  else probe_range t off len mask ((i + 1) land mask)

and equal_range data a b i len =
  i = len
  || String.unsafe_get data (a + i) = String.unsafe_get data (b + i)
     && equal_range data a b (i + 1) len

(* The slot of the word at [off], [len]: its own, or the empty one where it would go. *)
let slot t off len =
  let mask = Array.length t.slots - 1 in
  probe_range t off len mask (hash t.data off len land mask)

let grow t =
  let old_slots = t.slots and old_values = t.values in
  t.slots <- Array.make (2 * Array.length old_slots) empty;
  t.values <- Array.make (2 * Array.length old_slots) 0;
  for i = 0 to Array.length old_slots - 1 do
    let k = old_slots.(i) in
    if k <> empty then (
      let j = slot t (k lsr 16) (k land 0xffff) in
      t.slots.(j) <- k;
      t.values.(j) <- old_values.(i))
  done

let add t ~keep off len v =
  if off < 0 || len < 0 || len > 0xffff || off + len > String.length t.data then
    invalid_arg "Lexicon.add";
  if 2 * (t.n + 1) > Array.length t.slots then grow t;
  let i = slot t off len in
  if t.slots.(i) = empty then (
    t.slots.(i) <- (off lsl 16) lor len;
    t.values.(i) <- v;
    t.n <- t.n + 1)
  else if keep = `Last then t.values.(i) <- v

let rec probe t s len mask i =
  let k = Array.unsafe_get t.slots i in
  if k = empty then -1
  else if k land 0xffff = len && equal_from t.data (k lsr 16) s 0 len then
    Array.unsafe_get t.values i
  else probe t s len mask ((i + 1) land mask)

let find t s =
  let len = String.length s in
  if len > 0xffff then -1
  else
    let mask = Array.length t.slots - 1 in
    probe t s len mask (hash s 0 len land mask)

let length t = t.n

(* ── Tests ── *)

(* The [k]th of the 341 words over a to d of up to four letters, shortest first: drawn as numbers,
   a list of hundreds of words is generated without a generator per letter. *)
let%fixture word k =
  let rec go k len =
    if k < 1 lsl (2 * len) then (k, len) else go (k - (1 lsl (2 * len))) (len + 1)
  in
  let k, len = go k 0 in
  String.init len (fun i -> Char.chr (Char.code 'a' + ((k lsr (2 * i)) land 3)))

let%test "the numbered words are the 341 words of up to four letters over a to d" =
  let all = List.init 341 word in
  List.length (List.sort_uniq compare all) = 341
  && List.for_all
       (fun w -> String.length w <= 4 && String.for_all (fun c -> c >= 'a' && c <= 'd') w)
       all

let%prop "a lexicon answers as a hash table of the same words, first or last value kept" =
  Fennec_hunt_prop.forall ~count:300
    QCheck2.Gen.(
      triple (list_size (int_range 0 400) (map word (int_range 0 340))) bool (int_range 1 64))
    (fun (words, last, room) ->
      let data = String.concat " " words in
      (* Room for few words, so the table grows while it is filled. *)
      let t = create ~words:room data and h = Hashtbl.create 16 in
      let keep = if last then `Last else `First in
      ignore
        (List.fold_left
           (fun (off, v) w ->
             let len = String.length w in
             add t ~keep off len v;
             if last || not (Hashtbl.mem h w) then Hashtbl.replace h w v;
             (off + len + 1, v + 1))
           (0, 0) words);
      length t = Hashtbl.length h
      && Hashtbl.fold (fun w v ok -> ok && find t w = v) h true
      && List.for_all
           (fun w -> Hashtbl.mem h w || find t w = -1)
           [ ""; "a"; "abcd"; "dddd"; "e"; "aaaaa" ])

let%test "a range past the string is refused" =
  let t = create "abc" in
  match add t ~keep:`First 2 2 0 with exception Invalid_argument _ -> length t = 0 | () -> false
