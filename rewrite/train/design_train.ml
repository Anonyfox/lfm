(* design.machine's fit (rewrite/defaults.md 5): every corpus page through lfm's own style engine and
   Design_features, a logistic model over features standardized against the human pages, every
   group of pages held out in turn, a threshold that keeps at most 1 % of unseen human pages above
   it, and the report. Never shipped.

     dune exec rewrite/train/design_train.exe              # fit and print the report
     dune exec rewrite/train/design_train.exe -- --write   # also write the model and the report

   Pages come from Lfm_train.Page_corpus (~/.cache/lfm-corpus/pages). Features are cached beside the
   corpus by page and feature names, so a refit after a change to the model reads no page again. *)
open Lfm_base
module F = Lfm_check.Design_features
module C = Lfm_train.Page_corpus

let here = "rewrite/train"

(* ── Features ── *)

let cache_file () = Filename.concat (C.root ()) "features.tsv"
let names_key = String.concat "," (Array.to_list F.names)

let read_cache () =
  let t = Hashtbl.create 1024 in
  (match Fs.read (cache_file ()) with
  | Some s ->
      List.iter
        (fun line ->
          match String.split_on_char '\t' line with
          | key :: names :: values when names = names_key ->
              Hashtbl.replace t key (Array.of_list (List.map float_of_string values))
          | _ -> ())
        (String.split_on_char '\n' s)
  | None -> ());
  t

let write_cache t =
  let b = Buffer.create 65536 in
  Hashtbl.iter
    (fun key x ->
      Buffer.add_string b key;
      Buffer.add_char b '\t';
      Buffer.add_string b names_key;
      Array.iter (fun v -> Buffer.add_string b (Printf.sprintf "\t%.9g" v)) x;
      Buffer.add_char b '\n')
    t;
  Out_channel.with_open_bin (cache_file ()) (fun oc -> Buffer.output_buffer oc b)

(* One page as lfm checks it: parsed, styled with every file it loads, painted, measured. *)
let features (p : C.page) =
  let base, files = C.files p in
  match Fs.read (Filename.concat p.folder "page.html") with
  | None -> None
  | Some html -> (
      let files =
        List.filter_map
          (fun (url, path) ->
            Option.map (fun data -> { Lfm_native.Style.url; data }) (Fs.read path))
          files
      in
      match
        ( Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = html; charset = None }) ],
          Lfm_native.Style.compute ~files
            ~paths:(base :: List.map (fun (f : Lfm_native.Style.file) -> f.url) files)
            ~props:Lfm_check.Styles.names
            [ ((), { Lfm_native.Style.html; base; sheets = [] }) ] )
      with
      | Ok [ ((), Ok d) ], Ok [ ((), Ok st) ] ->
          let page = Lfm_check.Page.v ~styles:st ~url:base ~file:"page.html" ~bytes:html d.nodes in
          let c = Lfm_check.Ctx.make page in
          if Lfm_check.Styles.available c then F.of_page c else None
      | _ -> None)

(* ── The fit ── *)

let mean_scale xs =
  let n = float (Array.length xs) and d = Array.length xs.(0) in
  let mean = Array.init d (fun k -> Array.fold_left (fun s x -> s +. x.(k)) 0. xs /. n) in
  let scale =
    Array.init d (fun k ->
        let v = Array.fold_left (fun s x -> s +. ((x.(k) -. mean.(k)) ** 2.)) 0. xs /. n in
        Float.max 1e-6 (Float.sqrt v))
  in
  (mean, scale)

let median xs k =
  let a = Array.map (fun x -> x.(k)) xs in
  Array.sort compare a;
  a.(Array.length a / 2)

let sigmoid z = 1. /. (1. +. Float.exp (-.z))

(* Logistic regression by Newton's method with an L2 penalty, each class weighing half. *)
let nonneg = Array.map (fun n -> List.mem n F.generator_signals) F.names

let fit ?(lambda = 1.0) (z : float array array) (y : bool array) =
  let n = Array.length z and d = Array.length z.(0) in
  let pos = Array.fold_left (fun a b -> if b then a + 1 else a) 0 y in
  let wp = 0.5 /. float (max 1 pos) and wn = 0.5 /. float (max 1 (n - pos)) in
  let w = Array.make (d + 1) 0. in
  let xi i k = if k = d then 1. else z.(i).(k) in
  for _ = 1 to 60 do
    let g = Array.make (d + 1) 0. and h = Array.make_matrix (d + 1) (d + 1) 0. in
    for i = 0 to n - 1 do
      let s = ref 0. in
      for k = 0 to d do
        s := !s +. (w.(k) *. xi i k)
      done;
      let p = sigmoid !s and c = if y.(i) then wp else wn in
      let r = p -. if y.(i) then 1. else 0. in
      for k = 0 to d do
        g.(k) <- g.(k) +. (c *. r *. xi i k);
        for l = 0 to d do
          h.(k).(l) <- h.(k).(l) +. (c *. p *. (1. -. p) *. xi i k *. xi i l)
        done
      done
    done;
    for k = 0 to d - 1 do
      g.(k) <- g.(k) +. (lambda *. w.(k) /. float n);
      h.(k).(k) <- h.(k).(k) +. (lambda /. float n)
    done;
    h.(d).(d) <- h.(d).(d) +. 1e-9;
    (* Solve h · step = g by Gaussian elimination. *)
    let m = Array.map Array.copy h and v = Array.copy g in
    for col = 0 to d do
      let piv = ref col in
      for r = col + 1 to d do
        if Float.abs m.(r).(col) > Float.abs m.(!piv).(col) then piv := r
      done;
      let t = m.(col) in
      m.(col) <- m.(!piv);
      m.(!piv) <- t;
      let t = v.(col) in
      v.(col) <- v.(!piv);
      v.(!piv) <- t;
      for r = col + 1 to d do
        let f = m.(r).(col) /. m.(col).(col) in
        for c = col to d do
          m.(r).(c) <- m.(r).(c) -. (f *. m.(col).(c))
        done;
        v.(r) <- v.(r) -. (f *. v.(col))
      done
    done;
    let step = Array.make (d + 1) 0. in
    for r = d downto 0 do
      let s = ref v.(r) in
      for c = r + 1 to d do
        s := !s -. (m.(r).(c) *. step.(c))
      done;
      step.(r) <- !s /. m.(r).(r)
    done;
    Array.iteri (fun k s -> w.(k) <- w.(k) -. s) step;
    (* Projected: a generator signal's weight stays at zero or above. *)
    Array.iteri (fun k nn -> if nn && w.(k) < 0. then w.(k) <- 0.) nonneg
  done;
  (Array.sub w 0 d, w.(d))

let logit (weights, bias) zx =
  let s = ref bias in
  Array.iteri (fun k w -> s := !s +. (w *. zx.(k))) weights;
  !s

let quantile q xs =
  let a = Array.copy xs in
  Array.sort compare a;
  if Array.length a = 0 then infinity
  else a.(min (Array.length a - 1) (int_of_float (Float.ceil (q *. float (Array.length a))) - 1))

type sample = { page : C.page; x : float array }

let folds = 10

let () =
  let write = Array.mem "--write" Sys.argv in
  let pages = C.list () in
  let cache = read_cache () in
  let todo = List.filter (fun (p : C.page) -> not (Hashtbl.mem cache p.folder)) pages in
  Printf.eprintf "%d pages, %d to measure\n%!" (List.length pages) (List.length todo);
  let measured =
    Lfm_par.run (fun par -> Lfm_par.map ~heavy:true par (fun p -> (p, features p)) todo)
  in
  List.iter
    (fun ((p : C.page), r) ->
      match r with Some x -> Hashtbl.replace cache p.folder x | None -> ())
    measured;
  write_cache cache;
  let samples =
    List.filter_map
      (fun (p : C.page) -> Option.map (fun x -> { page = p; x }) (Hashtbl.find_opt cache p.folder))
      pages
  in
  let train = samples in
  let human =
    Array.of_list
      (List.filter_map (fun s -> if s.page.kind = C.Human then Some s.x else None) train)
  in
  if Array.length human < 20 then failwith "too few human pages to fit";
  (* Centred on the human pages, scaled by every page's spread: a feature human pages never show
     (gradient text) is not divided by nothing. *)
  let mean, _ = mean_scale human in
  let _, scale = mean_scale (Array.of_list (List.map (fun s -> s.x) train)) in
  let std x = Array.mapi (fun k v -> (v -. mean.(k)) /. scale.(k)) x in
  (* Groups to folds: every page of a group in one fold. *)
  let groups = List.sort_uniq compare (List.map (fun s -> s.page.group) train) in
  let fold_of = Hashtbl.create 64 in
  List.iter (fun g -> Hashtbl.replace fold_of g (Hashtbl.hash g mod folds)) groups;
  let fold s = Hashtbl.find fold_of s.page.group in
  let tr = Array.of_list train in
  let oof = Array.make (Array.length tr) 0. in
  for f = 0 to folds - 1 do
    let fit_set = List.filter (fun s -> fold s <> f) train in
    let model =
      fit
        (Array.of_list (List.map (fun s -> std s.x) fit_set))
        (Array.of_list (List.map (fun s -> s.page.kind = C.Generated) fit_set))
    in
    Array.iteri (fun i s -> if fold s = f then oof.(i) <- logit model (std s.x)) tr
  done;
  let human_oof =
    Array.of_list (List.filteri (fun i _ -> tr.(i).page.kind = C.Human) (Array.to_list oof))
  in
  (* Cross-calibrated: the threshold from the human pages of half the folds, measured on the rest. *)
  let threshold = quantile 0.99 human_oof in
  let rate_at t xs =
    if Array.length xs = 0 then 0.
    else
      float (Array.fold_left (fun n v -> if v > t then n + 1 else n) 0 xs)
      /. float (Array.length xs)
  in
  let kind_oof k pred =
    Array.of_list
      (List.filteri (fun i _ -> tr.(i).page.kind = k && pred (fold tr.(i))) (Array.to_list oof))
  in
  let even f = f mod 2 = 0 and odd f = f mod 2 = 1 in
  let t_even = quantile 0.99 (kind_oof C.Human even)
  and t_odd = quantile 0.99 (kind_oof C.Human odd) in
  let cross k = (rate_at t_even (kind_oof k odd) +. rate_at t_odd (kind_oof k even)) /. 2. in
  let final =
    fit (Array.map (fun s -> std s.x) tr) (Array.map (fun s -> s.page.kind = C.Generated) tr)
  in
  let final_threshold = threshold in
  let by_group k =
    List.filter_map
      (fun g ->
        let xs =
          Array.of_list
            (List.filteri
               (fun i _ -> tr.(i).page.group = g && tr.(i).page.kind = k)
               (Array.to_list oof))
        in
        if Array.length xs = 0 then None else Some (g, Array.length xs, rate_at threshold xs))
      groups
  in
  let pct f = Printf.sprintf "%.0f%%" (100. *. f) in
  let count k = List.length (List.filter (fun s -> s.page.kind = k) samples) in
  let b = Buffer.create 4096 in
  let say fmt = Printf.bprintf b fmt in
  say "# design.machine: measured on unseen groups\n\n";
  say
    "%d human pages: real pages of 2019 (Design2Code's 484 from C4, and Wayback snapshots of the \
     home pages of copy.machine's C4 domains) and the owner's production sites (horizon, the \
     shop), each site a group. %d generated pages: single-file landing pages from two OpenAI \
     models, and the Codex trials' compiled pages, which lfm's rules shaped. Every group is scored \
     by a model fitted without it (%d folds by group); the threshold keeps 1%% of unseen human \
     pages above it, and the rates are cross-calibrated: thresholds from the human pages of half \
     the folds, measured on the other half, both ways. The weights of the signals generators are \
     known for are kept at zero or above.\n\n"
    (count C.Human) (count C.Generated) folds;
  say "| | flagged |\n|---|---|\n";
  say "| human pages, all | %s of %d |\n" (pct (cross C.Human)) (count C.Human);
  (* The human sources apart, out of fold at the threshold: the 2019 pages and each production
     site. *)
  let source (p : C.page) =
    if String.starts_with ~prefix:"d2c-" p.group then "2019 pages (Design2Code)"
    else if p.group = "horizon" || p.group = "shop" then "production: " ^ p.group
    else "2019 pages (Wayback)"
  in
  List.iter
    (fun src ->
      let xs =
        Array.of_list
          (List.filteri
             (fun i _ -> tr.(i).page.kind = C.Human && source tr.(i).page = src)
             (Array.to_list oof))
      in
      if Array.length xs > 0 then
        say "| %s | %s of %d |\n" src (pct (rate_at threshold xs)) (Array.length xs))
    (List.sort_uniq compare
       (List.filter_map
          (fun s -> if s.page.kind = C.Human then Some (source s.page) else None)
          train));
  say "| generated pages | %s of %d |\n" (pct (cross C.Generated)) (count C.Generated);
  say "\n";
  say "Generated pages by source (out of fold):\n\n| source | pages | flagged |\n|---|---|---|\n";
  List.iter (fun (g, n, r) -> say "| %s | %d | %s |\n" g n (pct r)) (by_group C.Generated);
  say
    "\n\
     Weights of the final fit (standardized features):\n\n\
     | feature | weight | human median |\n\
     |---|---|---|\n";
  let w, _ = final in
  let order =
    List.sort
      (fun a b -> Float.compare (Float.abs w.(b)) (Float.abs w.(a)))
      (List.init (Array.length w) Fun.id)
  in
  List.iter (fun k -> say "| %s | %+.2f | %.3g |\n" F.names.(k) w.(k) (median human k)) order;
  print_string (Buffer.contents b);
  if write then begin
    Out_channel.with_open_bin (Filename.concat here "design-report.md") (fun oc ->
        Buffer.output_buffer oc b);
    (* An OCaml float literal: always a point or an exponent. *)
    let lit v =
      let t = Printf.sprintf "%.17g" v in
      if String.exists (fun c -> c = '.' || c = 'e' || c = 'n' || c = 'i') t then t else t ^ "."
    in
    let arr a = "[| " ^ String.concat "; " (Array.to_list (Array.map lit a)) ^ " |]" in
    let src =
      Printf.sprintf
        "(* The fitted model of design.machine. [fitted] is written by the training tool\n\
        \   (rewrite/train/design_train.ml) with the corpus report; until a fit exists it is \
         [None]. *)\n\n\
         type t = {\n\
        \  features : string array;\n\
        \  mean : float array;\n\
        \  scale : float array;\n\
        \  human : float array;\n\
        \  weights : float array;\n\
        \  bias : float;\n\
        \  threshold : float;\n\
         }\n\n\
         let fitted : t option =\n\
        \  Some\n\
        \    {\n\
        \      features = [| %s |];\n\
        \      mean = %s;\n\
        \      scale = %s;\n\
        \      human = %s;\n\
        \      weights = %s;\n\
        \      bias = %s;\n\
        \      threshold = %s;\n\
        \    }\n\
         [@@ocamlformat \"disable\"]\n"
        (String.concat "; " (Array.to_list (Array.map (Printf.sprintf "%S") F.names)))
        (arr mean) (arr scale)
        (arr (Array.init (Array.length F.names) (median human)))
        (arr (fst final))
        (lit (snd final))
        (lit final_threshold)
    in
    Out_channel.with_open_bin "lib/check/design_machine_model.ml" (fun oc -> output_string oc src)
  end
