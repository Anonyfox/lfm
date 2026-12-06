type t = Error | Warning

let to_string = function Error -> "error" | Warning -> "warn"
