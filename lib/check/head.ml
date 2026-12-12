let t_html = Tag.v "html"
let t_body = Tag.v "body"
let t_meta = Tag.v "meta"

type t = { html : int option; body : int option; metas : (string * int) list }

let key d i =
  let get k = String.lowercase_ascii (String.trim (Option.value ~default:"" (Dom.attr d i k))) in
  match get "property" with "" -> get "name" | k -> k

let fact =
  Ctx.Fact.v "head" (fun c ->
      let d = Ctx.dom c in
      let html = ref None and body = ref None and metas = ref [] in
      for i = Dom.length d - 1 downto 0 do
        if Dom.is d i t_html then html := Some i
        else if Dom.is d i t_body then body := Some i
        else if Dom.is d i t_meta && not (Dom.in_template d i) then metas := (key d i, i) :: !metas
      done;
      { html = !html; body = !body; metas = !metas })

let get c = Ctx.Fact.get c fact
let html c = (get c).html
let body c = (get c).body
let metas c = (get c).metas

let lang c =
  match html c with
  | Some i -> String.trim (Option.value ~default:"" (Dom.attr (Ctx.dom c) i "lang"))
  | None -> ""

let meta c k = List.filter_map (fun (k', i) -> if k' = k then Some i else None) (metas c)

let%fixture content c k =
  match meta c k with
  | i :: _ -> String.trim (Option.value ~default:"" (Dom.attr (Ctx.dom c) i "content"))
  | [] -> ""

let%test "one walk finds the html element, the body and every meta by key" =
  let c =
    Ctx.make
      (Probe.page
         {|<html lang=" de "><head><meta property="OG:Image" content=" a.png "><meta name="Description" content="d"><template><meta name="x"></template></head><body><p>t</p></body></html>|})
  in
  lang c = "de"
  && body c <> None
  && List.map fst (metas c) = [ "og:image"; "description" ]
  && content c "og:image" = "a.png"
  && meta c "x" = []
