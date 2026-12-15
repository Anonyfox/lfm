open Lfm_base
module Output = Lfm_compile.Output
module B = Lfm_compile.Build

(* A page without its stylesheets: what must stay equal for a change to be a stylesheet swap. *)
let without_styles html =
  let n = String.length html in
  let b = Buffer.create n in
  let rec go start i =
    match String.index_from_opt html i '<' with
    | None -> Buffer.add_substring b html start (n - start)
    | Some k ->
        let skip j =
          Buffer.add_substring b html start (k - start);
          go j j
        in
        if Text.at_ci html k "<style" then
          let rec close j =
            match String.index_from_opt html j '<' with
            | None -> Buffer.add_substring b html start (n - start)
            | Some j when Text.at_ci html j "</style>" -> skip (j + 8)
            | Some j -> close (j + 1)
          in
          close (k + 6)
        else if Text.at_ci html k "<link" then
          match String.index_from_opt html k '>' with
          | Some j
            when Text.contains (String.lowercase_ascii (String.sub html k (j - k))) "stylesheet" ->
              skip (j + 1)
          | _ -> go start (k + 1)
        else go start (k + 1)
  in
  go 0 0;
  Buffer.contents b

type change = { reload : string list; css : string list }

(* Pages that are new, gone or changed reload; a page whose change is all in its stylesheets swaps
   them. *)
let diff before after =
  let old = Hashtbl.create 64 in
  List.iter (fun (p, h) -> Hashtbl.replace old p h) before;
  let reload = ref [] and css = ref [] in
  List.iter
    (fun (p, h) ->
      match Hashtbl.find_opt old p with
      | Some h' when h' = h -> ()
      | Some h' when without_styles h' = without_styles h -> css := p :: !css
      | _ -> reload := p :: !reload)
    after;
  let now = Hashtbl.create 64 in
  List.iter (fun (p, _) -> Hashtbl.replace now p ()) after;
  List.iter (fun (p, _) -> if not (Hashtbl.mem now p) then reload := p :: !reload) before;
  { reload = List.sort compare !reload; css = List.sort compare !css }

type version = { frame : B.frame; refs : (string * Output.body) list }

type t = {
  mutable good : (string * version) list;
  mutable latest : (string * version) list;
  mutable assets : Output.t list;
  mutable sources : (string, Output.body) Hashtbl.t;
  mutable public : (string, Output.body) Hashtbl.t;
  mutable served : (string, Output.body) Hashtbl.t;
  mutable broken : string list;
}

let create () =
  {
    good = [];
    latest = [];
    assets = [];
    sources = Hashtbl.create 0;
    public = Hashtbl.create 0;
    served = Hashtbl.create 0;
    broken = [];
  }

let url path = if path = "/" then path else path ^ "/"

(* Generated names occur in HTML, srcsets, stylesheets and module imports.
   A page owns the transitive closure, so replacing one page releases just
   its references. Mutable sources need a snapshot. Encodes are immutable. *)
let references find html reads =
  let seen = Hashtbl.create 32 in
  let rec visit path =
    if not (Hashtbl.mem seen path) then
      match find path with
      | None -> ()
      | Some body ->
          Hashtbl.add seen path body;
          if List.mem (Filename.extension path) [ ".css"; ".js"; ".mjs"; ".svg" ] then
            Option.iter (scan (Filename.dirname path)) (Output.read body)
  and scan dir s =
    let n = String.length s in
    let part = function
      | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.' | '/' | '%' | '~' -> true
      | _ -> false
    in
    let rec start i = if i > 0 && part s.[i - 1] then start (i - 1) else i in
    let rec stop i = if i < n && part s.[i] then stop (i + 1) else i in
    let rec go from =
      match String.index_from_opt s from '.' with
      | None -> ()
      | Some dot ->
          let i = start dot and j = stop (dot + 1) in
          (if j > dot + 1 then
             let token = String.sub s i (j - i) in
             match Text.find token "_assets/" with
             | Some k -> visit (String.sub token k (String.length token - k))
             | None when token.[0] = '/' -> visit (String.sub token 1 (String.length token - 1))
             | None ->
                 let name =
                   if String.starts_with ~prefix:"./" token then
                     String.sub token 2 (String.length token - 2)
                   else token
                 in
                 visit (if dir = "." then name else Filename.concat dir name));
          if j < n then go (j + 1)
    in
    go 0
  in
  scan "." html;
  List.iter visit reads;
  Hashtbl.to_seq seen |> List.of_seq |> List.sort compare

let index t assets =
  if t.assets != assets then (
    let sources = Hashtbl.create 512 and public = Hashtbl.create 64 in
    List.iter
      (fun (o : Output.t) ->
        let body =
          match o.body with
          | Copy _ -> (
              match Hashtbl.find_opt t.sources o.path with
              | Some data when String.starts_with ~prefix:"_assets/" o.path -> data
              | _ -> Output.Bytes (Option.value ~default:"" (Output.read o.body)))
          | body -> body
        in
        Hashtbl.replace sources o.path body;
        if not (String.starts_with ~prefix:"_assets/" o.path) then
          Hashtbl.replace public o.path body)
      assets;
    t.assets <- assets;
    t.sources <- sources;
    t.public <- public)

let versions rows = List.map (fun (p, v) -> (url p, v.frame.html)) rows

let changed old path v =
  match List.assoc_opt path old with
  | None -> true
  | Some prev ->
      let same (path, body) (name, data) =
        path = name && (String.starts_with ~prefix:"_assets/" path || body = data)
      in
      prev != v && (prev.frame <> v.frame || not (List.equal same prev.refs v.refs))

let update t ~first ~output ~pages ~broken (input : B.preview) =
  let same = t.assets == input.assets in
  index t input.assets;
  let latest =
    List.map
      (fun (f : B.frame) ->
        let v =
          match List.assoc_opt f.path t.latest with
          | Some v
            when same
                 && (v.frame.html == f.html || v.frame.html = f.html)
                 && v.frame.url = f.url && v.frame.output = f.output && v.frame.reads = f.reads ->
              v
          | _ -> { frame = f; refs = references (Hashtbl.find_opt t.sources) f.html f.reads }
        in
        (f.path, v))
      input.frames
  in
  let changed_frames =
    if first then []
    else
      List.filter_map
        (fun (path, v) -> if changed t.latest path v then Some v.frame else None)
        latest
  in
  let good =
    List.filter_map
      (fun path ->
        match List.assoc_opt path latest with
        | Some v when not (List.mem path broken) -> Some (path, v)
        | _ -> (
            match List.assoc_opt path t.good with
            | Some v -> Some (path, v)
            | None ->
                let output_file =
                  match List.assoc_opt path latest with
                  | Some v -> v.frame.output
                  | None -> Lfm_site.Model.output_file ~slash:true path
                in
                let read f = Fs.read (Filename.concat output f) in
                let html =
                  Option.value ~default:"<!doctype html><body></body>" (read output_file)
                in
                let refs =
                  references
                    (fun name ->
                      if
                        (not (String.starts_with ~prefix:"_assets/" name))
                        || List.mem ".." (String.split_on_char '/' name)
                      then None
                      else Option.map (fun s -> Output.Bytes s) (read name))
                    html []
                in
                Some
                  ( path,
                    { frame = { B.path; output = output_file; url = ""; html; reads = [] }; refs }
                  )))
      pages
  in
  let c = diff (versions t.good) (versions good) in
  let force =
    List.filter_map
      (fun (p, v) ->
        if
          (List.mem p t.broken && not (List.mem p broken))
          || (changed t.good p v && not (List.mem (url p) c.css))
        then Some (url p)
        else None)
      good
  in
  let served = Hashtbl.create 512 in
  let add prefix (o : Output.t) = Hashtbl.replace served (prefix ^ o.path) o.body in
  List.iter (add "") input.downloads;
  List.iter (add "_dev/distribution/") input.packages;
  List.iter (add "_dev/preview/") input.previews;
  List.iter
    (fun (p, v) ->
      Hashtbl.replace served (Lfm_site.Model.output_file ~slash:true p) (Output.Bytes v.frame.html);
      Hashtbl.replace served v.frame.output (Output.Bytes v.frame.html);
      List.iter (fun (k, b) -> Hashtbl.replace served k b) v.refs)
    good;
  t.good <- good;
  t.latest <- latest;
  t.served <- served;
  t.broken <- broken;
  ( {
      reload = List.sort_uniq compare (force @ c.reload);
      css = List.filter (fun p -> not (List.mem p force)) c.css;
    },
    changed_frames )

(* Paint with precisely the version's content-addressed resources. Public
   URLs can also be constructed by a script, so keep those available. *)
let resources t files =
  let hashed = Hashtbl.create 256 and loose = ref [] in
  List.iter
    (fun (f : Lfm_native.Style.file) ->
      match Text.find f.url "/_assets/" with
      | None -> loose := f :: !loose
      | Some i -> Hashtbl.replace hashed (String.sub f.url (i + 1) (String.length f.url - i - 1)) f)
    files;
  fun path ->
    match List.assoc_opt path t.latest with
    | None -> []
    | Some v ->
        List.rev_append !loose
          (List.filter_map (fun (name, _) -> Hashtbl.find_opt hashed name) v.refs)

let answer t path =
  let get key =
    match Hashtbl.find_opt t.served key with
    | Some _ as v -> v
    | None -> Hashtbl.find_opt t.public key
  in
  let rel = String.sub path 1 (String.length path - 1) in
  let key = if String.ends_with ~suffix:"/" path then rel ^ "index.html" else rel in
  match get key with
  | Some body -> (
      let mime = Http.mime key in
      match Output.read body with
      | Some s ->
          Http.respond
            ~headers:[ ("Content-Type", mime) ]
            200
            (if String.starts_with ~prefix:"text/html" mime then Http.inject s Client.script else s)
      | None -> Http.text 404 "File missing.")
  | None when get (rel ^ "/index.html") <> None ->
      Http.respond ~headers:[ ("Location", Http.encode path ^ "/") ] 301 ""
  | None when path = "/" -> Http.respond ~headers:[ ("Location", "/_dev/") ] 302 ""
  | None -> Http.text 404 (path ^ " is not in the site's output.")

let%test "a change reloads the pages it changed, swaps stylesheets where only they changed" =
  let page css body = "<head>" ^ css ^ "</head><body>" ^ body ^ "</body>" in
  let before =
    [
      ("/", page {|<link rel=stylesheet href=/_assets/a-1.css>|} "home");
      ("/b/", page "<style>p{color:red}</style>" "b");
      ("/c/", page "" "c");
      ("/gone/", page "" "g");
    ]
  in
  let after =
    [
      ("/", page {|<link rel=stylesheet href=/_assets/a-2.css>|} "home");
      ("/b/", page "<style>p{color:blue}</style>" "b changed");
      ("/c/", page "" "c");
      ("/new/", page "" "n");
    ]
  in
  diff before after = { reload = [ "/b/"; "/gone/"; "/new/" ]; css = [ "/" ] }
  && diff after after = { reload = []; css = [] }

let%test "one broken page pins its old stylesheet and imports until it recovers" =
  let t = create () in
  let page path html =
    { B.path; output = Lfm_site.Model.output_file ~slash:true path; url = ""; html; reads = [] }
  in
  let input ver =
    let css = "_assets/" ^ ver ^ ".css" in
    let html = "<link rel=stylesheet href=/" ^ css ^ ">" in
    let file path data = { Output.path; body = Bytes data } in
    {
      B.frames = [ page "/" (html ^ "index"); page "/a" (html ^ ver) ];
      assets =
        [
          file css ("body{background:url(./" ^ ver ^ ".png)}"); file ("_assets/" ^ ver ^ ".png") ver;
        ];
      files = [];
      paths = [];
      downloads = [];
      packages = [];
      previews = [];
    }
  in
  let run ?(first = false) broken = update t ~first ~output:"" ~pages:[ "/"; "/a" ] ~broken in
  let before = input "old" and after = input "new" in
  let _, startup = run ~first:true [] before in
  let browser, draw = run [ "/a" ] after in
  let get p = (answer t p).body in
  let held =
    Text.contains (get "/a/") "old.css"
    && Text.contains (get "/") "new.css"
    && get "/_assets/old.png" = "old"
    && get "/_assets/new.png" = "new"
  in
  let fixed, again = run [] after in
  startup = [] && held
  && browser = { reload = []; css = [ "/" ] }
  && List.length draw = 2
  && again = [] && fixed.reload = [ "/a/" ]
  && (answer t "/_assets/old.png").status = 404
  && (answer t "/_assets/old.css").status = 404
  && (answer t "/_assets/new.png").status = 200

let%test "a public image edit redraws its reader only" =
  let t = create () in
  let frame path html =
    { B.path; output = Lfm_site.Model.output_file ~slash:true path; url = ""; html; reads = [] }
  in
  let run data =
    update t ~first:false ~output:"" ~pages:[ "/"; "/a" ] ~broken:[]
      {
        B.frames = [ frame "/" "<img src=/hero.png>"; frame "/a" "unrelated" ];
        assets = [ { Output.path = "hero.png"; body = Bytes data } ];
        files = [];
        paths = [];
        downloads = [];
        packages = [];
        previews = [];
      }
  in
  ignore (run "one");
  match run "two" with
  | { reload = [ "/" ]; css = [] }, [ f ] -> f.path = "/" && (answer t "/hero.png").body = "two"
  | _ -> false
