(* copy.machine's fit (design section 13). Never shipped.

     dune exec rewrite/train/train.exe -- [--corpus DIR] [--write]

   Reads the corpus (corpus.exe, generate.exe), measures every 500-word window with the code the rule
   runs (Machine.measure), and fits two logistic profiles over features standardized against each
   language's human writing: older (COLING's older models) and current (Claude and GPT). Shared
   weights are fitted on all languages; each language refines them, held close by an L2 penalty
   toward the shared fit. Every source group is held out in turn and scored by a model fitted without
   it; the thresholds come from those unseen scores: per language, at most 1 % of human windows and
   2 % of human windows in lfm's genres (web copy and books) above them, the same for whole
   documents. --write replaces lib/lang/machine_model.ml with the fit on everything and
   rewrite/train/report.md with the measured rates. *)
open Lfm_base
module M = Lfm_lang.Machine
module MM = Lfm_lang.Machine_model

type kind = Human | Older | Current

type window = {
  doc : int;
  lang : string;
  group : string;
  genre : string;
  kind : kind;
  f : float array;
}

let nf = Array.length M.names

(* ── The corpus ── *)

let load dir =
  let files sub =
    let d = Filename.concat dir sub in
    if Sys.file_exists d then
      List.map (Filename.concat d)
        (List.filter (fun f -> Filename.check_suffix f ".jsonl") (Array.to_list (Sys.readdir d)))
    else []
  in
  List.concat_map
    (fun path ->
      List.filter_map
        (fun line ->
          match Json.of_string line with
          | Ok (`Assoc l) ->
              let s k = match List.assoc_opt k l with Some (`String v) -> v | _ -> "" in
              let label = match List.assoc_opt "label" l with Some (`Int i) -> i | _ -> 0 in
              let ps =
                match List.assoc_opt "paragraphs" l with
                | Some (`List ps) -> List.filter_map (function `String p -> Some p | _ -> None) ps
                | _ -> []
              in
              let kind =
                if label = 0 then Human else if s "source" = "generated" then Current else Older
              in
              Some (s "lang", s "group", s "genre", kind, ps)
          | _ -> None)
        (String.split_on_char '\n' (Option.value ~default:"" (Fs.read path))))
    (List.sort compare (files "human" @ files "generated"))

(* Every window of every document, in batches the engines take at once. *)
let measure docs =
  let docs = Array.of_list docs in
  let out = ref [] in
  let batch = 300 in
  let n = Array.length docs in
  let k = ref 0 in
  while !k < n do
    let chunk = Array.sub docs !k (min batch (n - !k)) in
    (match M.measure (Array.to_list (Array.map (fun (lang, _, _, _, ps) -> (lang, ps)) chunk)) with
    | Error e -> failwith e
    | Ok per ->
        List.iteri
          (fun j ws ->
            let lang, group, genre, kind, _ = chunk.(j) in
            List.iter
              (fun (_, f, words) ->
                if words >= M.min_words then
                  out := { doc = !k + j; lang; group; genre; kind; f } :: !out)
              ws)
          per);
    k := !k + batch;
    Printf.eprintf "\rmeasured %d of %d documents%!" (min !k n) n
  done;
  prerr_newline ();
  Array.of_list (List.rev !out)

(* ── Linear algebra for 31 parameters ── *)

(* Solve A x = b for a symmetric positive definite A, by Cholesky. *)
let solve a b =
  let n = Array.length b in
  let l = Array.make_matrix n n 0. in
  for i = 0 to n - 1 do
    for j = 0 to i do
      let s = ref a.(i).(j) in
      for k = 0 to j - 1 do
        s := !s -. (l.(i).(k) *. l.(j).(k))
      done;
      if i = j then l.(i).(i) <- sqrt (Float.max !s 1e-12) else l.(i).(j) <- !s /. l.(j).(j)
    done
  done;
  let y = Array.make n 0. in
  for i = 0 to n - 1 do
    let s = ref b.(i) in
    for k = 0 to i - 1 do
      s := !s -. (l.(i).(k) *. y.(k))
    done;
    y.(i) <- !s /. l.(i).(i)
  done;
  let x = Array.make n 0. in
  for i = n - 1 downto 0 do
    let s = ref y.(i) in
    for k = i + 1 to n - 1 do
      s := !s -. (l.(k).(i) *. x.(k))
    done;
    x.(i) <- !s /. l.(i).(i)
  done;
  x

let sigmoid x = 1. /. (1. +. exp (-.x))

(* Weighted logistic regression by Newton's method; weights (not the bias) are pulled toward [prior]
   with strength [lambda]. Rows are (z, label, weight). *)
let logistic ?(prior = Array.make nf 0.) ~lambda rows =
  let p = nf + 1 in
  let beta = Array.make p 0. in
  Array.blit prior 0 beta 0 nf;
  let iterate () =
    let h = Array.make_matrix p p 0. and g = Array.make p 0. in
    List.iter
      (fun ((z : float array), y, w) ->
        let eta = ref beta.(nf) in
        for i = 0 to nf - 1 do
          eta := !eta +. (beta.(i) *. z.(i))
        done;
        let mu = sigmoid !eta in
        let r = w *. (mu -. y) and v = w *. Float.max (mu *. (1. -. mu)) 1e-9 in
        let x i = if i = nf then 1. else z.(i) in
        for i = 0 to p - 1 do
          let xi = x i in
          g.(i) <- g.(i) +. (r *. xi);
          for j = 0 to i do
            h.(i).(j) <- h.(i).(j) +. (v *. xi *. x j)
          done
        done)
      rows;
    for i = 0 to p - 1 do
      for j = i + 1 to p - 1 do
        h.(i).(j) <- h.(j).(i)
      done
    done;
    for i = 0 to nf - 1 do
      g.(i) <- g.(i) +. (lambda *. (beta.(i) -. prior.(i)));
      h.(i).(i) <- h.(i).(i) +. lambda
    done;
    let step = solve h g in
    let change = ref 0. in
    Array.iteri
      (fun i s ->
        beta.(i) <- beta.(i) -. s;
        change := Float.max !change (Float.abs s))
      step;
    !change
  in
  let rec go k = if k < 30 && iterate () > 1e-7 then go (k + 1) in
  go 0;
  { MM.weights = Array.sub beta 0 nf; bias = beta.(nf) }

(* ── Fitting ── *)

let median a =
  let a = Array.copy a in
  Array.sort compare a;
  let n = Array.length a in
  if n = 0 then 0. else if n mod 2 = 1 then a.(n / 2) else (a.((n / 2) - 1) +. a.(n / 2)) /. 2.

let column ws i = Array.map (fun w -> w.f.(i)) ws

let baseline (human : window array) =
  let mean =
    Array.init nf (fun i ->
        let c = column human i in
        Array.fold_left ( +. ) 0. c /. float (max 1 (Array.length c)))
  in
  let scale =
    Array.init nf (fun i ->
        let c = column human i in
        let n = float (max 1 (Array.length c)) in
        let sd = sqrt (Array.fold_left (fun a x -> a +. ((x -. mean.(i)) ** 2.)) 0. c /. n) in
        if sd < 1e-9 then 1. else sd)
  in
  {
    MM.mean;
    scale;
    human = Array.init nf (fun i -> median (column human i));
    threshold = [| infinity; infinity |];
    document = None;
    refine = [| None; None |];
  }

(* How closely a language's refinement keeps to the shared weights (LFM_REFINE, for experiments). *)
let refine_lambda () =
  match Sys.getenv_opt "LFM_REFINE" with Some v -> float_of_string v | None -> 0.5

let langs = [ "en"; "de"; "fr"; "es"; "it"; "pt"; "nl"; "pl" ]
let profile_kind = [| Older; Current |]

(* Standardized as the rule does: against the language's baseline, or for the agnostic weights
   against "other" with the language-specific features left out. *)
let z (st : MM.baseline) ~agnostic (f : float array) =
  Array.mapi
    (fun i v ->
      if agnostic && M.language_specific M.features.(i) then 0.
      else
        let z = (v -. st.mean.(i)) /. st.scale.(i) in
        if M.capped M.features.(i) && z < 0. then 0. else z)
    f

(* Each class weighs the same in total. *)
let rows_for ws ~st ~agnostic kind =
  let pos = List.filter (fun w -> w.kind = kind) ws
  and neg = List.filter (fun w -> w.kind = Human) ws in
  let np = List.length pos and nn = List.length neg in
  if np < 20 || nn < 20 then None
  else
    let row y w' w = (z (st w.lang) ~agnostic w.f, y, w') in
    Some (List.map (row 1. (0.5 /. float np)) pos @ List.map (row 0. (0.5 /. float nn)) neg)

(* [norm]: the windows whose human writing the baselines are taken from. Held-out evaluation passes
   every window, so a held-out source still shapes its language's mean and spread (no labels, two
   moments a feature) while the weights and thresholds never see it. *)
let fit ?norm (ws : window array) =
  let human =
    Array.of_list
      (List.filter (fun w -> w.kind = Human) (Array.to_list (Option.value ~default:ws norm)))
  in
  let by_lang l = Array.of_list (List.filter (fun w -> w.lang = l) (Array.to_list human)) in
  let bases =
    List.filter_map
      (fun l ->
        let h = by_lang l in
        if Array.length h >= 30 then Some (l, baseline h) else None)
      langs
  in
  let other = baseline human in
  let st l = Option.value ~default:other (List.assoc_opt l bases) in
  let all = Array.to_list ws in
  let unfitted = { MM.weights = Array.make nf 0.; bias = -20. } in
  let shared agnostic =
    Array.map
      (fun kind ->
        match rows_for all ~st:(if agnostic then fun _ -> other else st) ~agnostic kind with
        | Some rows -> logistic ~lambda:1e-3 rows
        | None -> unfitted)
      profile_kind
  in
  let full = shared false and agnostic = shared true in
  let bases =
    List.map
      (fun (l, b) ->
        let mine = List.filter (fun w -> w.lang = l) all in
        ( l,
          {
            b with
            MM.refine =
              Array.mapi
                (fun k kind ->
                  Option.map
                    (fun rows -> logistic ~prior:full.(k).weights ~lambda:(refine_lambda ()) rows)
                    (rows_for mine ~st ~agnostic:false kind))
                profile_kind;
          } ))
      bases
  in
  { MM.features = M.names; full; agnostic; langs = bases @ [ ("other", other) ] }

(* ── Calibration on unseen groups ── *)

(* A held-out window, or a document as the mean of its windows, as calibration sees it. *)
type item = { logits : float array; window : window }

type scored = {
  w : window;
  logit : float array;
  other : float array;  (** As a language lfm does not know. *)
}

let held_out ws =
  let groups = List.sort_uniq compare (Array.to_list (Array.map (fun w -> w.group) ws)) in
  List.concat_map
    (fun g ->
      Printf.eprintf "\rholding out %-40s%!" g;
      let train = Array.of_list (List.filter (fun w -> w.group <> g) (Array.to_list ws)) in
      let m = fit ~norm:ws train in
      List.filter_map
        (fun w ->
          if w.group <> g then None
          else Some { w; logit = M.logits m ~lang:w.lang w.f; other = M.logits m ~lang:"xx" w.f })
        (Array.to_list ws))
    groups
  |> fun r ->
  prerr_newline ();
  r

let quantile q a =
  let a = Array.copy a in
  Array.sort compare a;
  let n = Array.length a in
  if n = 0 then infinity else a.(min (n - 1) (int_of_float (Float.round (q *. float (n - 1)))))

let lfm_genre g = g = "web" || g = "book"

(* Thresholds per profile on the log-odds scale. Each profile gets a share of the false-alarm
   budget ([a] for older, [1 - a] for current, in tenths); for each split, the largest budget whose
   union stays within [rate] of human windows overall and [genre_rate] in lfm's genres. The split
   that catches the most generated windows wins: a weak profile spends no budget it cannot use. *)
let calibrate ?(min = 50) ~rate ~genre_rate (human : (float array * string) list)
    (generated : float array list) =
  if List.length human < min then None
  else
    let col k = Array.of_list (List.map (fun (l, _) -> l.(k)) human) in
    let cols = [| col 0; col 1 |] in
    let at a q =
      [| quantile (1. -. (a *. q)) cols.(0); quantile (1. -. ((1. -. a) *. q)) cols.(1) |]
    in
    let flags t (l : float array) = l.(0) > t.(0) || l.(1) > t.(1) in
    let share t pred =
      let xs = List.filter (fun (_, g) -> pred g) human in
      if xs = [] then 0.
      else float (List.length (List.filter (fun (l, _) -> flags t l) xs)) /. float (List.length xs)
    in
    let ok a q =
      let t = at a q in
      share t (fun _ -> true) <= rate && share t lfm_genre <= genre_rate
    in
    let rec search a lo hi k =
      if k = 0 then lo
      else
        let mid = (lo +. hi) /. 2. in
        if ok a mid then search a mid hi (k - 1) else search a lo mid (k - 1)
    in
    let candidates =
      List.map
        (fun a ->
          let t = at a (search a 0. (2. *. rate) 30) in
          (List.length (List.filter (flags t) generated), Float.abs (a -. 0.5), t))
        (List.init 11 (fun i -> float i /. 10.))
    in
    (* Most caught; on a tie, the split nearest the middle. *)
    let best =
      List.fold_left
        (fun (bc, bd, bt) (c, d, t) ->
          if c > bc || (c = bc && d < bd) then (c, d, t) else (bc, bd, bt))
        (List.hd candidates) (List.tl candidates)
    in
    let _, _, t = best in
    Some t

let () =
  let home = Option.value ~default:"." (Sys.getenv_opt "HOME") in
  let corpus = ref (Filename.concat home ".cache/lfm-corpus")
  and write = ref false
  and diagnose = ref [] in
  let rec parse = function
    | "--corpus" :: d :: r ->
        corpus := d;
        parse r
    | "--diagnose" :: l :: r ->
        diagnose := l :: !diagnose;
        parse r
    | "--write" :: r ->
        write := true;
        parse r
    | [] -> ()
    | a :: _ ->
        prerr_endline ("unknown argument " ^ a);
        exit 2
  in
  parse (List.tl (Array.to_list Sys.argv));
  let docs = load !corpus in
  Printf.eprintf "%d documents\n%!" (List.length docs);
  let ws = Lfm_par.run (fun _ -> measure docs) in
  Printf.eprintf "%d windows\n%!" (Array.length ws);
  (* How far generated windows sit from human writing, per feature, in human standard deviations. *)
  List.iter
    (fun lang ->
      let mine = List.filter (fun w -> w.lang = lang) (Array.to_list ws) in
      let human = Array.of_list (List.filter (fun w -> w.kind = Human) mine) in
      let gen = List.filter (fun w -> w.kind = Current) mine in
      let b = baseline human in
      Printf.printf "%s: %d human, %d current windows\n" lang (Array.length human) (List.length gen);
      let rows =
        List.init nf (fun i ->
            let z = List.map (fun w -> (w.f.(i) -. b.mean.(i)) /. b.scale.(i)) gen in
            (M.names.(i), List.fold_left ( +. ) 0. z /. float (max 1 (List.length z)), b.mean.(i)))
      in
      List.iter
        (fun (n, z, m) -> Printf.printf "  %-26s %+6.2f  (human mean %.4g)\n" n z m)
        (List.sort (fun (_, a, _) (_, b, _) -> compare (Float.abs b) (Float.abs a)) rows))
    (List.rev !diagnose);
  (* And each source's current-profile log-odds under a fit on everything: where the tail sits. *)
  if !diagnose <> [] then begin
    let m = fit ws in
    List.iter
      (fun lang ->
        let groups =
          List.sort_uniq compare
            (List.filter_map
               (fun w -> if w.lang = lang then Some w.group else None)
               (Array.to_list ws))
        in
        List.iter
          (fun g ->
            let ls =
              Array.of_list
                (List.filter_map
                   (fun w ->
                     if w.lang = lang && w.group = g then Some (M.logits m ~lang w.f).(1) else None)
                   (Array.to_list ws))
            in
            Printf.printf "  %-34s n=%4d  median %+6.2f  p90 %+6.2f  p99 %+6.2f\n" g
              (Array.length ls) (quantile 0.5 ls) (quantile 0.9 ls) (quantile 0.99 ls))
          groups)
      (List.rev !diagnose);
    (* The human windows that score highest: what the threshold has to clear. *)
    let docs = Array.of_list docs in
    List.iter
      (fun lang ->
        let top =
          List.filter_map
            (fun w ->
              if w.lang = lang && w.kind = Human then Some ((M.logits m ~lang w.f).(1), w) else None)
            (Array.to_list ws)
          |> List.sort (fun (a, _) (b, _) -> compare b a)
          |> List.filteri (fun i _ -> i < 8)
        in
        List.iter
          (fun (l, w) ->
            let _, _, _, _, ps = docs.(w.doc) in
            let text = String.concat " " ps in
            Printf.printf "  %+5.2f %-12s %s\n" l w.group
              (if String.length text > 160 then String.sub text 0 160 else text))
          top)
      (List.rev !diagnose)
  end;
  if !diagnose <> [] then exit 0;
  let unseen = held_out ws in
  let model = fit ws in
  let langs_and_other = langs @ [ "other" ] in
  (* Per language, and as "other" every language read as one lfm does not know: the held-out
     windows, and the documents of two windows or more with their mean log-odds. *)
  let windows_of lang =
    List.filter_map
      (fun s ->
        if lang = "other" || s.w.lang = lang then
          Some { logits = (if lang = "other" then s.other else s.logit); window = s.w }
        else None)
      unseen
  in
  let documents_of (items : item list) : item list =
    let tbl = Hashtbl.create 256 in
    List.iter
      (fun (i : item) ->
        Hashtbl.replace tbl i.window.doc
          (i :: Option.value ~default:[] (Hashtbl.find_opt tbl i.window.doc)))
      items;
    Hashtbl.fold
      (fun _ (is : item list) acc ->
        match is with
        | first :: _ :: _ ->
            let n = float (List.length is) in
            {
              first with
              logits =
                Array.init 2 (fun k ->
                    List.fold_left (fun a (i : item) -> a +. i.logits.(k)) 0. is /. n);
            }
            :: acc
        | _ -> acc)
      tbl []
    |> List.sort (fun (a : item) (b : item) -> compare a.window.doc b.window.doc)
  in
  (* Thresholds from items: windows at 1% of human windows (2% in lfm's genres); documents the same
     where at least 100 human documents make a 1% quantile mean something, else the window
     thresholds judge a text's mean, as the rule does. *)
  let window_thresholds ?min (items : item list) =
    calibrate ?min ~rate:0.01 ~genre_rate:0.02
      (List.filter_map
         (fun i -> if i.window.kind = Human then Some (i.logits, i.window.genre) else None)
         items)
      (List.filter_map (fun i -> if i.window.kind <> Human then Some i.logits else None) items)
  in
  let document_thresholds (items : item list) =
    if List.length (List.filter (fun i -> i.window.kind = Human) items) < 100 then None
    else window_thresholds ~min:100 items
  in
  let never = [| infinity; infinity |] in
  let model =
    {
      model with
      langs =
        List.map
          (fun (l, (b : MM.baseline)) ->
            let ws = windows_of l in
            ( l,
              {
                b with
                threshold = Option.value ~default:never (window_thresholds ws);
                document = document_thresholds (documents_of ws);
              } ))
          model.langs;
    }
  in
  (* The rates, measured where nothing that set them was seen: every source by a model fitted
     without it, and every document by thresholds calibrated on the other half of the documents
     (split by document, then swapped and pooled). *)
  let flagged (t : float array) (i : item) = Array.exists2 (fun l t -> l > t) i.logits t in
  let cross (items : item list) ~thresholds ~fallback =
    let half p = List.filter (fun i -> p (i.window.doc mod 2 = 0)) items in
    List.concat_map
      (fun (fit_on, judge) ->
        let t =
          match thresholds fit_on with
          | Some t -> t
          | None -> Option.value ~default:never (fallback fit_on)
        in
        List.map (fun i -> (i, flagged t i)) judge)
      [ (half Fun.id, half not); (half not, half Fun.id) ]
  in
  let rate (results : (item * bool) list) (pred : item -> bool) =
    let xs = List.filter (fun (i, _) -> pred i) results in
    (List.length (List.filter snd xs), List.length xs)
  in
  let cell (a, n) ~decimals =
    if n = 0 then "–"
    else
      Printf.sprintf
        (if decimals then "%.1f%% of %d" else "%.0f%% of %d")
        (100. *. float a /. float n)
        n
  in
  let b = Buffer.create 4096 in
  Buffer.add_string b
    (Printf.sprintf
       "# copy.machine: measured on unseen sources\n\n\
        %d documents, %d windows of %d+ words of running prose. Every source group is scored by a \
        model fitted without it, and every document by thresholds calibrated on the other half of \
        the documents. Thresholds aim at 1%% of human windows (2%% in lfm's genres, web copy and \
        books); documents of two windows or more are judged on their mean log-odds, against \
        document thresholds where a language has 100 human documents or more, else against the \
        window thresholds.\n\n\
        | | windows flagged: human | lfm genres | current models | older models | documents \
        flagged: human | current models |\n\
        |---|---|---|---|---|---|---|\n"
       (List.length docs) (Array.length ws) M.min_words);
  List.iter
    (fun lang ->
      let items = windows_of lang in
      let win =
        cross items ~thresholds:(fun x -> window_thresholds ~min:25 x) ~fallback:(fun _ -> None)
      in
      let docs_items = documents_of items in
      let doc =
        cross docs_items ~thresholds:document_thresholds ~fallback:(fun half ->
            window_thresholds ~min:25
              (List.filter (fun i -> List.exists (fun d -> d.window.doc = i.window.doc) half) items))
      in
      Buffer.add_string b
        (Printf.sprintf "| %s | %s | %s | %s | %s | %s | %s |\n" lang
           (cell (rate win (fun i -> i.window.kind = Human)) ~decimals:true)
           (cell
              (rate win (fun i -> i.window.kind = Human && lfm_genre i.window.genre))
              ~decimals:true)
           (cell (rate win (fun i -> i.window.kind = Current)) ~decimals:false)
           (cell (rate win (fun i -> i.window.kind = Older)) ~decimals:false)
           (cell (rate doc (fun i -> i.window.kind = Human)) ~decimals:true)
           (cell (rate doc (fun i -> i.window.kind = Current)) ~decimals:false)))
    langs_and_other;
  print_string (Buffer.contents b);
  if !write then begin
    Fs.write_atomic "rewrite/train/report.md" (Buffer.contents b);
    Fs.write_atomic "lib/lang/machine_model.ml" (Lfm_train.Model_source.render model);
    print_endline "wrote lib/lang/machine_model.ml and rewrite/train/report.md"
  end
