(* The site's base URL, split once: everything that needs its origin or its path asks here. *)

type base = { origin : string; path : string }

let base s =
  if s = "" then None
  else
    let after_scheme = match Lfm_base.Text.find s "://" with Some i -> i + 3 | None -> 0 in
    match String.index_from_opt s after_scheme '/' with
    | Some i -> Some { origin = String.sub s 0 i; path = String.sub s i (String.length s - i) }
    | None -> Some { origin = s; path = "" }

let to_string b = b.origin ^ b.path
let origin b = b.origin
let path = function Some b -> b.path | None -> ""
let base_path b = path b ^ "/"
let absolute b u = match b with Some b -> b.origin ^ u | None -> u
let at_host_root = function Some b -> b.path = "" | None -> false

let%test "a base URL as its origin and path" =
  let b = base "https://x.dev/docs" in
  b = Some { origin = "https://x.dev"; path = "/docs" }
  && base "https://x.dev" = Some { origin = "https://x.dev"; path = "" }
  && base "" = None
  && base_path b = "/docs/"
  && base_path (base "https://x.dev") = "/"
  && base_path None = "/"
  && absolute b "/docs/a.png" = "https://x.dev/docs/a.png"
  && absolute None "/a.png" = "/a.png"
  && at_host_root (base "https://x.dev")
  && (not (at_host_root b))
  && not (at_host_root None)
