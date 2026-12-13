open Lfm_base

type t = {
  kind : string;
  name : string;
  page : string;
  path : string option;
  output : (string * string) list;
  package : string;
  distribution : (string * string) list;
  previews : (string * string) list;
  findings : Diagnostic.t list;
  editions : (string * int) list;
  stores : bool;
  owner : string list;
  step : string option;
  calls : string list option;
}

let v (c : Context.t) ~kind ~name ?path ?(output = []) ?(distribution = []) ?(previews = [])
    ?(editions = []) ?stores ?(owner = []) ?step ?(calls = Some []) findings =
  let inside = Context.distribution c kind in
  let under = List.map (fun (p, b) -> (inside ^ "/" ^ p, b)) in
  {
    kind;
    name;
    page = c.path;
    path;
    output;
    package = inside;
    distribution = under distribution;
    previews = under previews;
    findings = Lfm_check.Page.leveled (Context.levels c) findings;
    editions;
    stores = Option.value ~default:(Context.in_shops c kind) stores;
    owner;
    step;
    calls;
  }

let folder ~output ~distribution t =
  match (t.path, t.distribution) with
  | Some p, _ when t.output <> [] -> Some (Filename.concat output p)
  | _, _ :: _ -> Some (Filename.concat distribution t.package)
  | _ -> None

let leaks products pages =
  List.concat_map
    (fun t ->
      match t.path with
      | None -> []
      | Some path ->
          List.filter_map
            (fun (template, bytes) ->
              if Text.contains bytes path then
                Some
                  (Rule.at Deliver_rules.leak template
                     (Printf.sprintf
                        "The page names the download folder %s: anyone could take the files \
                         without paying."
                        (Text.quote path))
                     ~fix:
                       "Remove the link or text; buyers reach the download page from the \
                        checkout's success URL only.")
              else None)
            pages)
    products

let%test "a page that names a download folder leaks it; one that does not, does not" =
  let c = Context.v "p" in
  let sold =
    v c ~kind:"deck" ~name:"Briefing" ~path:"q7m2xk9vbp4tw8rn"
      ~output:[ ("q7m2xk9vbp4tw8rn/index.html", "") ]
      []
  in
  let quiet = v c ~kind:"paper" ~name:"Paper" [] in
  match
    leaks [ sold; quiet ]
      [ ("a.html", {|<a href="/q7m2xk9vbp4tw8rn/">get</a>|}); ("b.html", "<p>Buy</p>") ]
  with
  | [ d ] -> (
      d.rule = Rule.id Deliver_rules.leak
      && match d.location with Some l -> l.file = "a.html" | None -> false)
  | _ -> false

let%test "files go inside the kind's folder; the folder is the download folder, else the package's"
    =
  let c = Context.v ~path:"/talks" "site/talks" in
  let t = v c ~kind:"deck" ~name:"x" ~distribution:[ ("en/deck.zip", "z") ] [] in
  t.distribution = [ ("talks/deck/en/deck.zip", "z") ]
  && folder ~output:"out" ~distribution:"dist" t = Some "dist/talks/deck"
  && folder ~output:"out" ~distribution:"dist"
       (v c ~kind:"deck" ~name:"x" ~path:"q7m2xk9vbp4tw8rn"
          ~output:[ ("q7m2xk9vbp4tw8rn/a", "") ]
          [])
     = Some "out/q7m2xk9vbp4tw8rn"
