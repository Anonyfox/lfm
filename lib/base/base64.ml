(* Standard Base64 with padding (RFC 4648), for data URLs and embedded data. One allocation, no
   Buffer. *)
let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

let encode s =
  let n = String.length s in
  let out = Bytes.create ((n + 2) / 3 * 4) in
  let byte i = Char.code (String.unsafe_get s i) in
  let put o k = Bytes.unsafe_set out o alphabet.[k land 63] in
  let rec go i o =
    if i + 3 <= n then (
      let v = (byte i lsl 16) lor (byte (i + 1) lsl 8) lor byte (i + 2) in
      put o (v lsr 18);
      put (o + 1) (v lsr 12);
      put (o + 2) (v lsr 6);
      put (o + 3) v;
      go (i + 3) (o + 4))
    else if i + 2 = n then (
      let v = (byte i lsl 16) lor (byte (i + 1) lsl 8) in
      put o (v lsr 18);
      put (o + 1) (v lsr 12);
      put (o + 2) (v lsr 6);
      Bytes.unsafe_set out (o + 3) '=')
    else if i + 1 = n then (
      let v = byte i lsl 16 in
      put o (v lsr 18);
      put (o + 1) (v lsr 12);
      Bytes.unsafe_set out (o + 2) '=';
      Bytes.unsafe_set out (o + 3) '=')
  in
  go 0 0;
  Bytes.unsafe_to_string out

(* Forgiving, as browsers read data URLs: whitespace is skipped, padding is optional, anything else
   outside the alphabet makes the text unreadable. Written into one buffer of the largest size the
   text can decode to, so megabytes of embedded data decode at memory speed. *)
(* Each byte's value: 0 to 63 in either alphabet, 64 for what is skipped, 65 for anything else. *)
let values =
  String.init 256 (fun i ->
      Char.chr
        (match Char.chr i with
        | 'A' .. 'Z' -> i - 65
        | 'a' .. 'z' -> i - 71
        | '0' .. '9' -> i + 4
        | '+' | '-' -> 62
        | '/' | '_' -> 63
        | ' ' | '\t' | '\n' | '\r' | '\x0c' | '=' -> 64
        | _ -> 65))

let decode s =
  let n = String.length s in
  let out = Bytes.create ((n / 4 * 3) + 3) in
  let value i = Char.code (String.unsafe_get values (Char.code (String.unsafe_get s i))) in
  let rec go i acc bits o =
    if bits = 0 && i + 4 <= n then
      (* Four letters at once, the common case; a value of 64 or more sets bit 6 of its place. *)
      let v =
        (value i lsl 18) lor (value (i + 1) lsl 12) lor (value (i + 2) lsl 6) lor value (i + 3)
      in
      if v land 0x1041040 = 0 then (
        Bytes.unsafe_set out o (Char.unsafe_chr (v lsr 16));
        Bytes.unsafe_set out (o + 1) (Char.unsafe_chr ((v lsr 8) land 0xff));
        Bytes.unsafe_set out (o + 2) (Char.unsafe_chr (v land 0xff));
        go (i + 4) 0 0 (o + 3))
      else one i acc bits o
    else if i >= n then Some (Bytes.sub_string out 0 o)
    else one i acc bits o
  and one i acc bits o =
    match value i with
    | 64 -> go (i + 1) acc bits o
    | 65 -> None
    | v ->
        let acc = (acc lsl 6) lor v land 0xffffff and bits = bits + 6 in
        if bits >= 8 then (
          Bytes.unsafe_set out o (Char.unsafe_chr ((acc lsr (bits - 8)) land 0xff));
          go (i + 1) acc (bits - 8) (o + 1))
        else go (i + 1) acc bits o
  in
  go 0 0 0 0

let%test "decode reads what encode writes, and what browsers forgive" =
  decode "Zm9vYmFy" = Some "foobar"
  && decode "Zm9vYg" = Some "foob"
  && decode "Zm9v\nYmE=" = Some "fooba"
  && decode "Zm9v*" = None

let%prop "decode undoes encode [budget 100ms: 100 random strings]" =
 fun (s : string) -> decode (encode s) = Some s

let%test "RFC 4648 vectors" =
  List.for_all
    (fun (a, b) -> encode a = b)
    [
      ("", "");
      ("f", "Zg==");
      ("fo", "Zm8=");
      ("foo", "Zm9v");
      ("foob", "Zm9vYg==");
      ("fooba", "Zm9vYmE=");
      ("foobar", "Zm9vYmFy");
      ("\xff\xfe\x00", "//4A");
    ]

let%prop "the length is always padded to four [budget 100ms: 100 random strings]" =
 fun (s : string) -> String.length (encode s) = (String.length s + 2) / 3 * 4
