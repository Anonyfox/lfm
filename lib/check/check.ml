type visitor = { visit : int -> unit; finish : unit -> unit }
type on = Page | Every | Tags of Tag.t list

type t = {
  name : string;
  rules : Lfm_base.Rule.t list;
  on : on;
  start : Ctx.t -> visitor;
  explains : (Lfm_base.Diagnostic.t -> bool) option;
}

let nothing () = ()

let make ?explains name rules on start =
  if rules = [] then invalid_arg ("Check: " ^ name ^ " reports no rule");
  { name; rules; on; start; explains }

let on_of = function
  | None -> Every
  | Some tags -> Tags (List.sort_uniq compare (List.map Tag.v tags))

let elements name rules ?tags start = make name rules (on_of tags) start

let each name rules ?tags f =
  make name rules (on_of tags) (fun c -> { visit = f c; finish = nothing })

let page ?explains name rules f =
  make ?explains name rules Page (fun c -> { visit = ignore; finish = (fun () -> f c) })
