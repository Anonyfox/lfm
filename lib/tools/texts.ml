(* Prose read from a tool's inputs: Markdown, text or HTML, with each block's line and the text's
   language. Shared by lfm tools slop and lfm tools read. *)
open Lfm_base

type doc = {
  name : string;
  lang : string;
  blocks : (string * int) array;  (** Each block's text and the line it starts on. *)
}

(* A text's blocks with their lines, and its language: as given, else the page's own, else told
   from the text. *)
let read ?lang (t : Input.text) =
  let from_blocks bs =
    Array.of_list (List.map (fun (b : Lfm_lang.Prose.block) -> (b.text, b.line)) bs)
  in
  let told blocks =
    match lang with
    | Some l -> Lfm_check.Copy_engine.language l ""
    | None ->
        Lfm_check.Copy_engine.language "" (String.concat " " (Array.to_list (Array.map fst blocks)))
  in
  match t.kind with
  | Markdown ->
      let blocks = from_blocks (Lfm_lang.Prose.of_markdown t.body) in
      { name = t.name; lang = told blocks; blocks }
  | Plain ->
      let blocks = from_blocks (Lfm_lang.Prose.of_text t.body) in
      { name = t.name; lang = told blocks; blocks }
  | Html -> (
      match
        Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = t.body; charset = None }) ]
      with
      | Ok [ ((), Ok d) ] ->
          let c = Lfm_check.Ctx.make (Lfm_check.Page.v ~file:t.name ~bytes:t.body d.nodes) in
          let page_lang, prose = Lfm_check.Site.prose c in
          let blocks =
            Array.of_list
              (List.map
                 (fun (text, (l : Diagnostic.location)) ->
                   (text, match l.at with Some p -> p.line | None -> 0))
                 prose)
          in
          {
            name = t.name;
            lang =
              (match lang with Some l -> Lfm_check.Copy_engine.language l "" | None -> page_lang);
            blocks;
          }
      | _ -> { name = t.name; lang = "any"; blocks = [||] })
