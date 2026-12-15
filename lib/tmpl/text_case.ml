open Lfm_base

(* Index of the last entry starting at or before [cp]. *)
let floor table key cp =
  let rec search lo hi =
    if lo >= hi then lo - 1
    else
      let i = (lo + hi) / 2 in
      if key table.(i) <= cp then search (i + 1) hi else search lo i
  in
  search 0 (Array.length table)

let class_of cp =
  let table = Case_table.classes in
  snd table.(floor table fst cp)

(* The only context-dependent mapping is Greek capital sigma. Look past
   case-ignorable code points on either side, including combining marks. *)
let cased s i ~before =
  let rec go i =
    if i < 0 || i >= String.length s then false
    else
      let cp, len = Utf8.decode s i in
      match class_of cp with
      | Cased -> true
      | Other -> false
      | Ignorable -> if before then prev i else go (i + len)
  and prev i = i > 0 && go (Utf8.prev s i) in
  if before then prev i else go i

let map ~upper s =
  if String.for_all (fun c -> Char.code c < 128) s then
    (if upper then String.uppercase_ascii else String.lowercase_ascii) s
  else
    let out = Buffer.create (String.length s) in
    let table = Case_table.mappings in
    let rec loop i =
      if i < String.length s then (
        let cp, len = Utf8.decode s i in
        let j = floor table (fun (k, _, _) -> k) cp in
        (if
           cp = 0x3a3 && (not upper) && cased s i ~before:true
           && not (cased s (i + len) ~before:false)
         then Buffer.add_string out "ς"
         else if j < 0 then Buffer.add_substring out s i len
         else
           let k, lo, hi = table.(j) in
           if cp <> k then Buffer.add_substring out s i len
           else Buffer.add_string out (if upper then hi else lo));
        loop (i + len))
    in
    loop 0;
    Buffer.contents out

let uppercase = map ~upper:true
let lowercase = map ~upper:false
