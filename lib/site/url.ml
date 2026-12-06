(* The site's base URL, split once: everything that needs its origin or its path asks here. *)

let split base =
  let after_scheme = match Lfm_base.Text.find base "://" with Some i -> i + 3 | None -> 0 in
  match String.index_from_opt base after_scheme '/' with
  | Some i -> (String.sub base 0 i, String.sub base i (String.length base - i))
  | None -> (base, "")

let base_path base = snd (split base) ^ "/"
let absolute base u = if base = "" then u else fst (split base) ^ u
let at_host_root base = base <> "" && snd (split base) = ""

let%test "split" =
  split "https://x.dev" = ("https://x.dev", "")
  && split "https://x.dev/docs" = ("https://x.dev", "/docs")
  && split "" = ("", "")
  && base_path "https://x.dev/docs" = "/docs/"
  && base_path "https://x.dev" = "/"
  && absolute "https://x.dev/docs" "/docs/a.png" = "https://x.dev/docs/a.png"
  && absolute "" "/a.png" = "/a.png"
  && at_host_root "https://x.dev"
  && not (at_host_root "https://x.dev/docs")
