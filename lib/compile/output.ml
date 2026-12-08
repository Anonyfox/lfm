type body = Bytes of string | Link of string | Copy of string
type t = { path : string; body : body }

let assets = "_assets"
let asset name = assets ^ "/" ^ name
