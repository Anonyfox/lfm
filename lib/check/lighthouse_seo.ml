(* Lighthouse's SEO category, each audit answered by lfm's DOM. *)
open Lfm_base
open Lighthouse_audit

(* Every language's generic link texts, as one set. *)
let generic =
  let t = Hashtbl.create 256 in
  List.iter
    (fun (_, l) -> List.iter (fun s -> Hashtbl.replace t s ()) l)
    Lighthouse_data.generic_link_texts;
  t

let audits : audit list =
  let a id weight title fix judge = { id; category = Seo; weight; title; fix; judge = Some judge } in
  let unseen id weight title fix = { id; category = Seo; weight; title; fix; judge = None } in
  [
    a "is-crawlable" 4.043478260869565 "Page isn't blocked from indexing" "Remove noindex where the page should be found." (fun c ->
        let d = Ctx.dom c in
        let meta = List.exists (fun i -> Text.one_of (lower (attr d i "name")) [ "robots"; "googlebot" ]
            && (Text.contains (lower (attr d i "content")) "noindex" || Text.contains (lower (attr d i "content")) "none")) (named c "meta") in
        let header = List.exists (fun h -> Text.contains (String.lowercase_ascii h) "noindex") (Ctx.page c).robots_header in
        if meta || header then Fail [ (None, "noindex") ] else Pass);
    a "document-title" 1. "Document has a <title> element" "Give the page a <title>." (fun c ->
        let d = Ctx.dom c in
        match named c "title" with t :: _ when String.trim (Dom.text d t) <> "" -> Pass | _ -> Fail [ (None, "no title") ]);
    a "meta-description" 1. "Document has a meta description" "Write a meta description." (fun c ->
        let d = Ctx.dom c in
        if List.exists (fun i -> lower (attr d i "name") = "description" && String.trim (attr d i "content") <> "") (named c "meta")
        then Pass else Fail [ (None, "no meta description") ]);
    unseen "http-status-code" 1. "Page has successful HTTP status code" "Serve the page with 200.";
    a "link-text" 1. "Links have descriptive text" "Say where each link leads instead of \"click here\" or \"more\"." (fun c ->
        let d = Ctx.dom c in
        let links = List.filter (fun i -> has d i "href" && not (String.starts_with ~prefix:"#" (attr d i "href"))
            && not (String.starts_with ~prefix:"javascript:" (lower (attr d i "href"))) && shown d i) (named c "a") in
        judge_each links (fun i ->
            let t = lower (Text.squash (Dom.text d i)) in
            if Hashtbl.mem generic t then el i ("\"" ^ t ^ "\"") else None));
    a "crawlable-anchors" 1. "Links are crawlable" "Give links a real href." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> (has d i "href" || has d i "onclick") && shown d i) (named c "a")) (fun i ->
            let h = lower (attr d i "href") in
            if String.starts_with ~prefix:"javascript:" h || (h = "" && has d i "onclick") then el i (Dom.label d i ^ " is not a crawlable link") else None));
    unseen "robots-txt" 1. "robots.txt is valid" "Keep robots.txt valid.";
    a "image-alt" 1. "Image elements have [alt] attributes" "Give each informative image an alt." (fun c ->
        match (List.find (fun x -> x.id = "image-alt") Lighthouse_accessibility.audits).judge with
        | Some judge -> judge c
        | None -> Pass);
    a "hreflang" 1. "Document has a valid hreflang" "Use valid language codes (or x-default) in hreflang." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> has d i "hreflang") (named c "link")) (fun i ->
            let h = attr d i "hreflang" in
            if lower h = "x-default" || valid_lang h then None else el i ("hreflang=\"" ^ h ^ "\"")));
    a "canonical" 1. "Document has a valid rel=canonical" "Point the canonical at the page's own absolute URL." (fun c ->
        let d = Ctx.dom c in
        let cs = List.filter (fun i -> List.mem "canonical" (String.split_on_char ' ' (lower (attr d i "rel")))) (named c "link") in
        match cs with
        | [] -> Na
        | [ i ] -> (match Href.parse (attr d i "href") with Ok _ -> Pass | Error _ -> Fail [ (Some i, "not an absolute URL") ])
        | _ -> Fail [ (None, "several canonicals") ]);
  ]
[@@ocamlformat "disable"]
