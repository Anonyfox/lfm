(* Standard Base64 with padding (RFC 4648), for data URLs. One allocation, no Buffer. *)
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
