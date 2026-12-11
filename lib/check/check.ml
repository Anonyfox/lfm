type visitor = { visit : int -> unit; finish : unit -> unit }
type on = Page | Every | Tags of Tag.t list
type media = Both | Screen of string | Paper

type t = {
  name : string;
  rules : Lfm_base.Rule.t list;
  media : media;
  on : on;
  start : Ctx.t -> visitor;
  explains : (Lfm_base.Diagnostic.t -> bool) option;
}

let nothing () = ()

let make ?explains name rules media on start =
  if rules = [] then invalid_arg ("Check: " ^ name ^ " reports no rule");
  (match media with
  | Screen why when String.length (String.trim why) < 12 ->
      invalid_arg ("Check: " ^ name ^ " is for screens only without saying why")
  | _ -> ());
  { name; rules; media; on; start; explains }

let on_of = function
  | None -> Every
  | Some tags -> Tags (List.sort_uniq compare (List.map Tag.v tags))

let elements name ~media rules ?tags start = make name rules media (on_of tags) start

let each name ~media rules ?tags f =
  make name rules media (on_of tags) (fun c -> { visit = f c; finish = nothing })

let page ?explains name ~media rules f =
  make ?explains name rules media Page (fun c -> { visit = ignore; finish = (fun () -> f c) })

let on_screen c = match c.media with Paper -> false | Both | Screen _ -> true
let on_paper c = match c.media with Screen _ -> false | Both | Paper -> true
