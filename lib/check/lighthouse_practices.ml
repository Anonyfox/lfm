(* Lighthouse's best-practices category, each audit answered by lfm's DOM, styles, shipped files
   and script run. *)
open Lfm_base
open Lighthouse_audit
module S = Lfm_native.Style

let script_problems c = match Styles.script c with Some s -> s.problems | None -> []

(* The images Lighthouse's image audits look at: <img> rendered at the phone with object-fit: fill,
   not SVG, whose loaded file (the srcset candidate the phone picks) has known pixels; with their
   natural size and displayed size. *)
let lh_images c =
  if not (Styles.available c) then []
  else
    let d = Ctx.dom c in
    let v = Styles.phone in
    let loaded i w =
      let srcset = attr d i "srcset" in
      if String.trim srcset = "" then attr d i "src"
      else
        let slot =
          match List.rev (String.split_on_char ',' (attr d i "sizes")) with
          | last :: _ when String.ends_with ~suffix:"vw" (String.trim last) ->
              Option.value ~default:w
                (Option.map
                   (fun x -> x /. 100. *. 412.)
                   (float_of_string_opt
                      (String.sub (String.trim last) 0 (String.length (String.trim last) - 2))))
          | _ -> w
        in
        let cands =
          List.filter_map
            (fun cand ->
              match String.split_on_char ' ' (String.trim cand) |> List.filter (( <> ) "") with
              | [ u ] -> Some (1., u)
              | u :: desc :: _ ->
                  if String.ends_with ~suffix:"w" desc then
                    Option.map
                      (fun n -> (n /. Float.max 1. slot, u))
                      (float_of_string_opt (String.sub desc 0 (String.length desc - 1)))
                  else
                    Option.map
                      (fun n -> (n, u))
                      (float_of_string_opt (String.sub desc 0 (String.length desc - 1)))
              | [] -> None)
            (String.split_on_char ',' srcset)
          |> List.sort compare
        in
        match List.find_opt (fun (x, _) -> x >= 1.75) cands with
        | Some (_, u) -> u
        | None -> ( match List.rev cands with (_, u) :: _ -> u | [] -> attr d i "src")
    in
    List.filter_map
      (fun i ->
        if
          Dom.name d i <> "img"
          || (not (Styles.rendered c v i))
          || Styles.get c v i Styles.Object_fit <> "fill"
        then None
        else
          let _, _, w, h = Styles.box c v i in
          let w = Float.round w and h = Float.round h in
          let src = loaded i w in
          if w <= 1. || h <= 1. || Text.at_ci src (String.length src - 4) ".svg" then None
          else
            match Option.bind (Ctx.shipped_at c src) (fun (s : Page.shipped) -> s.pixels) with
            | Some (nw, nh) when nw > 0 && nh > 0 -> Some (i, (nw, nh), (w, h))
            | _ -> None)
      (elements c)

let audits : audit list =
  let a id weight title fix judge = { id; category = Best_practices; weight; title; fix; judge } in
  [
    a "is-on-https" 5. "Uses HTTPS" "Serve the page and every file it loads over HTTPS." (fun c ->
        let d = Ctx.dom c in
        let page_https = match Ctx.url c with Some u -> String.starts_with ~prefix:"https:" (Href.href u) | None -> true in
        (* What the page loads, not what it links to. *)
        let loads i =
          match Dom.name d i with
          | "img" | "script" | "iframe" | "source" | "video" | "audio" | "track" | "embed" -> Some (attr d i "src")
          | "link" when List.exists (fun r -> Text.one_of r [ "stylesheet"; "icon"; "preload"; "modulepreload"; "manifest" ])
                          (String.split_on_char ' ' (lower (attr d i "rel"))) -> Some (attr d i "href")
          | _ -> None
        in
        let insecure = List.filter_map (fun i ->
            match loads i with
            | Some u when Text.starts_with_ci ~prefix:"http://" (String.trim u) -> el i (u ^ " loads over HTTP")
            | _ -> None) (elements c) in
        if not page_https then Fail [ (None, "the page is not served over HTTPS") ] else fails insecure);
    a "redirects-http" 1. "Redirects HTTP traffic to HTTPS" "Let the host redirect HTTP to HTTPS." (fun c ->
        (* Judged when the page was asked for over HTTP, as Lighthouse judges it: a page asked
           for over HTTPS, built or read from a folder has nothing to redirect. *)
        match (Ctx.page c).fetched with
        | Some f -> (
            match (Href.parse f.asked, Href.parse f.final) with
            | Ok asked, Ok final when asked.scheme = "http" && not (Issues.local final) ->
                if final.scheme = "https" then Pass
                else Fail [ (None, f.asked ^ " is not redirected to HTTPS") ]
            | _ -> Na)
        | None -> Na);
    a "geolocation-on-start" 1. "Avoids requesting the geolocation permission on page load" "Ask for location only on a visitor's action." (fun c ->
        if List.exists (fun (p : S.problem) -> p.kind = S.Unverified && Text.contains p.message "geolocation") (script_problems c)
        then Fail [ (None, "a script asks for location on load") ] else Pass);
    a "notification-on-start" 1. "Avoids requesting the notification permission on page load" "Ask for notifications only on a visitor's action." (fun c ->
        if List.exists (fun (p : S.problem) -> p.kind = S.Unverified && Text.contains p.message "notifications") (script_problems c)
        then Fail [ (None, "a script asks for notifications on load") ] else Pass);
    a "paste-preventing-inputs" 3. "Allows users to paste into input fields" "Let fields accept pasting." (fun c ->
        let d = Ctx.dom c in
        fails (List.filter_map (fun i ->
            let h = lower (attr d i "onpaste") in
            if field d i && (Text.contains h "return false" || Text.contains h "preventdefault") then el i (Dom.label d i ^ " prevents pasting") else None)
            (elements c)));
    a "image-aspect-ratio" 1. "Displays images with correct aspect ratio" "Show images at their own aspect ratio, or crop with object-fit." (fun c ->
        let images = lh_images c in
        if images = [] then Na
        else
          fails (List.filter_map (fun (i, (nw, nh), (w, h)) ->
              let actual = Float.of_int nw /. Float.of_int nh in
              let target_h = w /. actual and target_w = h *. actual in
              let ok = if target_h < target_w then Float.abs (target_h -. h) < 2. else Float.abs (target_w -. w) < 2. in
              if ok || nw <= 5 || nh <= 5 then None
              else el i (Printf.sprintf "%s shows %.0f×%.0f of a %d×%d image" (Dom.label (Ctx.dom c) i) w h nw nh))
              images));
    a "image-size-responsive" 1. "Serves images with appropriate resolution" "Serve images at their displayed size times the screen's pixel ratio." (fun c ->
        let images = lh_images c in
        if images = [] then Na
        else
          let d = Ctx.dom c in
          let sw, sh = Styles.size Styles.phone in
          (* Lighthouse's phone has a pixel ratio of 1.75, quantized to 1.5; images over 64 px may
             fall a quarter short. *)
          fails (List.filter_map (fun (i, (nw, nh), (w, h)) ->
              let x, y, _, _ = Styles.box c Styles.phone i in
              let factor = if w > 64. || h > 64. then 0.75 else 1.0 in
              let need v = Float.ceil (factor *. 1.5 *. v) in
              let visible = w *. h > 0. && y <= Float.of_int sh && y +. h >= 0. && x <= Float.of_int sw && x +. w >= 0. in
              let smaller = h <= Float.of_int sh && w <= Float.of_int sw in
              let density = Text.contains (attr d i "srcset") "x," || String.ends_with ~suffix:"x" (String.trim (attr d i "srcset")) in
              if visible && smaller && (not density) && (Float.of_int nw < need w || Float.of_int nh < need h) then
                el i (Printf.sprintf "%s is %d×%d for %.0f×%.0f px" (Dom.label d i) nw nh w h)
              else None)
              images));
    a "doctype" 1. "Page has the HTML doctype" "Start the page with <!doctype html>." (fun c ->
        let b = String.lowercase_ascii (String.sub (Ctx.page c).bytes 0 (min 64 (String.length (Ctx.page c).bytes))) in
        if Text.contains (String.trim b |> fun s -> String.sub s 0 (min 15 (String.length s))) "<!doctype html" then Pass
        else Fail [ (None, "no <!doctype html>") ]);
    a "charset" 1. "Properly defines charset" "Declare <meta charset=\"utf-8\"> in the first 1024 bytes." (fun c ->
        let b = String.lowercase_ascii (String.sub (Ctx.page c).bytes 0 (min 1024 (String.length (Ctx.page c).bytes))) in
        if Text.contains b "charset" then Pass else Fail [ (None, "no charset in the first 1024 bytes") ]);
    a "deprecations" 5. "Avoids deprecated APIs" "Replace the deprecated feature as the finding says." (fun c ->
        fails (Issues.deprecations c));
    a "third-party-cookies" 5. "Avoids third-party cookies" "Drop what sets cookies from another site, or load it only after the visitor's consent." (fun c ->
        let seen = Hashtbl.create 4 in
        fails (List.filter_map (fun (el, (k : Cookies.t)) ->
            if k.third_party && not (Hashtbl.mem seen k.name) then begin
              Hashtbl.replace seen k.name ();
              Some (el, Printf.sprintf "the cookie %s, set by %s" k.name k.set_by)
            end else None) (Issues.cookies c)));
    a "errors-in-console" 1. "No browser errors logged to the console" "Fix the errors scripts and requests hit on load." (fun c ->
        let errs = List.filter (fun (p : S.problem) -> match p.kind with S.Uncaught | S.Console | S.Not_found -> true | _ -> false) (script_problems c) in
        fails (List.map (fun (p : S.problem) -> ((if p.el >= 0 then Some p.el else None), p.message)) errs));
    a "inspector-issues" 1. "No issues in the Issues panel in Chrome Devtools"
      "Fix what the finding names: mixed content, a Content Security Policy that blocks the page's own code, cookies Chrome flags, files a cross-origin policy blocks." (fun c ->
        let cookies = List.filter_map (fun (el, (k : Cookies.t)) ->
            if Cookies.issue k then
              Some (el, Printf.sprintf "the cookie %s, set by %s: %s" k.name k.set_by
                (String.concat "; " ((if k.third_party then [ "a third-party cookie" ] else []) @ k.problems)))
            else None) (Issues.cookies c) in
        fails (Issues.mixed c @ Issues.csp c @ cookies @ Issues.blocked c));
  ]
[@@ocamlformat "disable"]
