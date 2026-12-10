type t = { mutable s : int64 }

(* A seed mixed once, so seeds 1 and 2 start far apart. *)
let make seed = { s = Int64.mul (Int64.of_int seed) 0x9E3779B97F4A7C15L }

let next r =
  r.s <- Int64.add r.s 0x9E3779B97F4A7C15L;
  let z = r.s in
  let z = Int64.mul (Int64.logxor z (Int64.shift_right_logical z 30)) 0xBF58476D1CE4E5B9L in
  let z = Int64.mul (Int64.logxor z (Int64.shift_right_logical z 27)) 0x94D049BB133111EBL in
  Int64.logxor z (Int64.shift_right_logical z 31)

let int r n =
  if n < 1 then invalid_arg "Rng.int";
  let n64 = Int64.of_int n in
  (* Draws below the largest multiple of n are uniform; the rest are drawn again. *)
  let limit = Int64.sub 0L (Int64.unsigned_rem (Int64.sub 0L n64) n64) in
  let rec go () =
    let x = next r in
    if limit <> 0L && Int64.unsigned_compare x limit >= 0 then go ()
    else Int64.to_int (Int64.unsigned_rem x n64)
  in
  go ()

let shuffle r a =
  for i = Array.length a - 1 downto 1 do
    let j = int r (i + 1) in
    let t = a.(i) in
    a.(i) <- a.(j);
    a.(j) <- t
  done

let perm r n =
  let a = Array.init n Fun.id in
  shuffle r a;
  a

let%test "the same seed gives the same numbers; another seed others" =
  let draw seed =
    let r = make seed in
    List.init 8 (fun _ -> int r 1000)
  in
  draw 7 = draw 7 && draw 7 <> draw 8

let%test "draws are uniform enough: each of 10 buckets within 10 % of its share" =
  let r = make 1 and counts = Array.make 10 0 in
  for _ = 1 to 100_000 do
    let i = int r 10 in
    counts.(i) <- counts.(i) + 1
  done;
  Array.for_all (fun c -> abs (c - 10_000) < 1_000) counts

let%test "a permutation holds every index once" =
  let p = perm (make 3) 50 in
  List.sort compare (Array.to_list p) = List.init 50 Fun.id
