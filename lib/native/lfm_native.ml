external rs_version : unit -> string = "lfm_native_rs_version"
external go_version : unit -> string = "lfm_native_go_version"

let engines () = [ ("native", rs_version ()); ("go", go_version ()) ]
