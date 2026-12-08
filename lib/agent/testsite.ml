(* Tests' one-page site with its own agent state, shared by the hook's and the service's tests.
   Fixtures only: a release build strips them. *)

(* A fresh folder whose state/ holds the agent state for the length of [f]; [f] gets the folder. *)
let%fixture with_state f =
  Lfm_testkit.with_temp_dir "lfm-agent" @@ fun d ->
  State.with_base (Filename.concat d "state") (fun () -> f d)

let%fixture write root rel s = Lfm_base.Fs.write_atomic (Filename.concat root rel) s

let%fixture root_json =
  {|{"url":"https://x.dev","language":"en","description":"A site about tests."}|}

(* A clean page whose h1 holds [h1]. *)
let%fixture page ?(h1 = "{{ page.title }}") () =
  {|<!doctype html><html lang="{{ page.language }}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>|}
  ^ h1 ^ {|</h1><p>Text.</p></main></body></html>|}

(* A site in [d]/site with one page, index, whose template is [template] (a clean page by default);
   its root. *)
let%fixture site ?template d =
  let root = Filename.concat d "site" in
  write root "lfm-root.json" root_json;
  write root "index/lfm.json" {|{"title":"Home"}|};
  write root "index/page.html" (match template with Some t -> t | None -> page ());
  root
[@@ocamlformat "disable"]
