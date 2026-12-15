(* JSON escape primitives. Callers own the cursor, error position and
   policy for malformed surrogate pairs. *)
let hex = function
  | '0' .. '9' as c -> Char.code c - 48
  | 'a' .. 'f' as c -> Char.code c - 87
  | 'A' .. 'F' as c -> Char.code c - 55
  | _ -> -1

let escape = function
  | ('"' | '\\' | '/') as c -> Some c
  | 'n' -> Some '\n'
  | 'r' -> Some '\r'
  | 't' -> Some '\t'
  | 'b' -> Some '\b'
  | 'f' -> Some '\012'
  | _ -> None

let high u = u >= 0xD800 && u <= 0xDBFF
let low u = u >= 0xDC00 && u <= 0xDFFF
let pair u lo = 0x10000 + ((u - 0xD800) lsl 10) + (lo - 0xDC00)
