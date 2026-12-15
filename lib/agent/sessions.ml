(* Sessions, their work and what they have heard. Only the dev event loop updates these. *)
open Lfm_base
open Ownership
module C = Lfm_compile.Compile
module W = Windows
module S = Set.Make (String)

type cursor = {
  mutable unstable : bool;
  mutable files : S.t;
  mutable frames : S.t;
  mutable announced : S.t;
  mutable work : S.t;
  mutable pages : S.t;
  mutable seen : S.t;
  mutable named : S.t;
  mutable last : int;
  mutable blocked : int;
  mutable next : string;
  mutable progress : string;
  mutable reached : S.t;
  mutable tick : bool;
  mutable started : bool;
  mutable compiling : (string * int option) list;
  mutable printed : int option;
  mutable claimed : bool;
}

type t = {
  root : string;
  url : string;
  windows : W.t;
  live : (string, cursor) Hashtbl.t;
  mutable graph : Impact.t option;
  mutable generation : int;
  mutable ownership : Ownership.t;
  mutable brief : C.brief list;
  mutable products : Lfm_compile.Build.deliverable list;
}

let create ~root ~url =
  {
    root;
    url;
    windows = W.create root;
    live = Hashtbl.create 4;
    graph = None;
    generation = 0;
    ownership = Ownership.empty;
    brief = [];
    products = [];
  }

let graph t = t.graph

let place t files =
  match Option.bind t.graph (fun g -> List.find_map (Impact.page g) files) with
  | Some path when path <> "/" -> String.sub path 1 (String.length path - 1)
  | _ -> Filename.basename t.root

let observe t = W.observe t.windows
let stamp t file = Option.bind t.graph (fun g -> Impact.stamp g file)

let leave t id =
  W.leave t.windows id;
  Hashtbl.remove t.live id

let cursor t id =
  match Hashtbl.find_opt t.live id with
  | Some c -> c
  | None ->
      let files =
        if W.history t.windows = [] then S.of_list (State.owned ~root:t.root id) else S.empty
      in
      let c =
        {
          compiling = [];
          printed = None;
          claimed = false;
          unstable = false;
          announced = S.empty;
          files;
          frames = S.empty;
          work = S.empty;
          pages = S.empty;
          seen = S.empty;
          named = S.empty;
          last = (if S.is_empty files then t.generation else -1);
          blocked = -1;
          next = "";
          progress = "";
          reached = S.empty;
          tick = false;
          started = false;
        }
      in
      Hashtbl.add t.live id c;
      c

let phase t pages =
  let deliverables =
    List.filter (fun (d : Lfm_compile.Build.deliverable) -> S.mem d.page pages) t.products
  in
  let briefs = List.filter (fun (b : C.brief) -> S.mem b.path pages) t.brief in
  let s = { C.no_work with briefs; deliverables; pages = List.length briefs } in
  match C.pending s with
  | None -> ("", (if briefs = [] then "" else (C.next s).text), "")
  | Some (`Page b) -> (Lfm_compile.Brief.phase_name b.phase, (C.next s).text, C.progress s)
  | Some (`Deliverable kind) -> (kind, (C.next s).text, "")

let touched t graph change pages =
  let file = W.file change in
  List.iter
    (fun id ->
      match Hashtbl.find_opt t.live id with
      | None -> ()
      | Some c ->
          if not (S.mem file c.files) then State.remember ~root:t.root id file;
          c.files <- S.add file c.files;
          c.reached <- S.union c.reached pages;
          Option.iter (fun p -> c.pages <- S.add p c.pages) (Impact.own graph file);
          Option.iter
            (fun p ->
              if not (S.mem p c.work) then (
                c.work <- S.add p c.work;
                let _, next, progress = phase t c.work in
                c.next <- next;
                c.progress <- progress);
              if
                List.mem (Filename.basename file) [ "page.html"; "page.css"; "page.js" ]
                && Impact.verified graph p
              then c.tick <- true)
            (Impact.page graph file))
    (W.owners change)

let tool t (r : Rpc.request) id =
  let c = cursor t id in
  if r.starter then c.started <- true;
  match r.action with
  | Check Pre ->
      if r.printed then c.compiling <- (r.call, None) :: c.compiling;
      W.begin_call t.windows id r.call r.files
  | Check Hook ->
      c.printed <-
        (match List.assoc_opt r.call c.compiling with
        | Some generation -> generation
        | None -> if r.printed then Some t.generation else None);
      c.compiling <- List.remove_assoc r.call c.compiling;
      W.finish t.windows id r.call r.files
      |> List.iter (fun change ->
          Option.iter
            (fun g -> touched t g change (S.of_list (Impact.reaches g (W.file change))))
            t.graph;
          c.frames <- S.union c.frames (S.of_list (W.frames change));
          c.claimed <- true)
  | _ -> ()

(* Harnesses without an exported thread id still name the command in
   their call. Remember exactly which verdict it printed. *)
let compiled t session =
  Hashtbl.iter
    (fun id c ->
      if session = None || session = Some id then
        c.compiling <- List.map (fun (call, _) -> (call, Some t.generation)) c.compiling)
    t.live

let affected t graph changes =
  List.map
    (fun change ->
      let paths g = Impact.reaches g (W.file change) in
      let prior = Option.fold ~none:[] ~some:paths t.graph in
      (change, S.of_list (paths graph @ prior)))
    changes

let update t graph changes (s : C.summary) =
  let first = t.generation = 0 in
  let changes = affected t graph (if first then W.history t.windows @ changes else changes) in
  List.iter (fun (change, pages) -> touched t graph change pages) changes;
  t.generation <- t.generation + 1;
  t.ownership <-
    Ownership.update t.ownership ~previous:t.graph graph
      ~born:(if first then 0 else t.generation)
      changes s.findings;
  t.graph <- Some graph;
  t.brief <- s.briefs;
  t.products <- s.deliverables

let intersects pages (f : finding) = List.exists (fun p -> S.mem p pages) f.pages
let caused id f = List.exists (fun c -> List.mem id (W.owners c)) f.causes
let live t f = List.exists (fun c -> List.exists (Hashtbl.mem t.live) (W.owners c)) f.causes
let mine t id c f = caused id f || (intersects c.pages f && not (live t f))
let error f = f.d.severity = Severity.Error
let authors = Ownership.authors
let by t = Ownership.by t.ownership
let pages t = Ownership.pages t.ownership

let people t =
  Hashtbl.fold
    (fun id c acc ->
      let files = S.elements c.files |> List.map (Fs.relative ~base:t.root) in
      let findings =
        List.filter_map
          (fun f -> if mine t id c f then Some f.d else None)
          (Ownership.all t.ownership)
      in
      (label id, files, findings) :: acc)
    t.live []
  |> List.sort compare

let changing t paths =
  if paths <> [] then
    Hashtbl.iter
      (fun _ c -> if List.exists (fun p -> S.mem p c.reached) paths then c.unstable <- true)
      t.live

let frames t changes paths =
  match t.graph with
  | None -> ()
  | Some graph ->
      List.iter
        (fun (change, reached) ->
          let fresh = S.inter reached (S.of_list paths) in
          W.drawn change (S.elements fresh);
          List.iter
            (fun id ->
              Option.iter
                (fun c -> c.frames <- S.union (S.diff fresh c.announced) c.frames)
                (Hashtbl.find_opt t.live id))
            (W.owners change))
        (affected t graph changes);
      (* An early answer covered only this run. The next edit of the same
         page can produce a new drawing before the cursor is read again. *)
      Hashtbl.iter (fun _ c -> c.announced <- S.empty) t.live

(* A fresh dev may receive the request before the first graph exists. Only
   recover at answer time, and only from this session’s own files. *)
let ready t id =
  let c = cursor t id in
  if c.last < 0 then
    Option.iter
      (fun graph ->
        S.iter
          (fun file ->
            Option.iter (fun path -> c.pages <- S.add path c.pages) (Impact.own graph file);
            Option.iter (fun path -> c.work <- S.add path c.work) (Impact.page graph file))
          c.files)
      t.graph;
  c

let gate t id name =
  let c = ready t id in
  if c.blocked = t.generation then ""
  else
    let errors =
      List.filter_map
        (fun f -> if error f && mine t id c f then Some f.d else None)
        (Ownership.all t.ownership)
    in
    let page =
      match errors with d :: _ -> List.nth_opt (pages t d) 0 | [] -> S.min_elt_opt c.work
    in
    let name, errors =
      match page with
      | None -> (name, errors)
      | Some path ->
          (Lfm_compile.Build.frame_dir path, List.filter (fun d -> List.mem path (pages t d)) errors)
    in
    let phase, next, _ = phase t c.work in
    match Feedback.gate ~root:t.root ~name ~errors ~phase ~next with
    | None -> ""
    | Some reason ->
        c.blocked <- t.generation;
        reason

let started t c text =
  if not c.started then text
  else (
    c.started <- false;
    "lfm dev started · preview " ^ t.url ^ if text = "" then "" else "\n" ^ text)

let answer t id ~name ~ms ~printed =
  let c = ready t id in
  let printed = printed || c.printed = Some t.generation in
  c.printed <- None;
  if c.last = t.generation && not c.claimed then if printed then "" else started t c ""
  else
    let owned f =
      mine t id c f
      && (c.last < 0 || caused id f || (f.born > 0 && (f.born > c.last || S.mem f.key c.seen)))
    in
    let findings =
      List.filter_map
        (fun f -> if owned f then Some (f.key, f.d) else None)
        (Ownership.all t.ownership)
    in
    let _, next, progress = phase t c.work in
    let seen, delta =
      Feedback.delta ~present:(Ownership.mem t.ownership) ~seen:c.seen ~previous_next:c.next
        ~previous_progress:c.progress ~progress
        ~next:(if next = "" then None else Some next)
        findings
    in
    let old =
      List.filter
        (fun f ->
          error f && f.born < t.generation && intersects c.reached f
          && not (intersects c.pages f || live t f || S.mem f.key c.named))
        (Ownership.all t.ownership)
    in
    let prefix =
      match old with
      | [] -> []
      | first :: _ ->
          List.iter (fun f -> c.named <- S.add f.key c.named) old;
          Printf.sprintf "%s already there · %s %s · lfm compile shows all"
            (Human.plural (List.length old) "error")
            (Rule_id.to_string first.d.rule) (Feedback.where t.root first.d)
          :: []
    in
    let tick =
      c.tick
      && not (List.exists (fun f -> error f && intersects c.pages f) (Ownership.all t.ownership))
    in
    c.claimed <- false;
    c.seen <- seen;
    c.last <- t.generation;
    c.next <- next;
    c.progress <- progress;
    c.tick <- false;
    c.reached <- S.empty;
    let text =
      if printed then "" else Feedback.difference ~root:t.root ~name ~ms ~tick ~prefix delta
    in
    let frames = S.elements c.frames in
    c.frames <- S.empty;
    let unstable = c.unstable in
    c.unstable <- false;
    if printed then ""
    else
      let text = Feedback.frames frames (started t c text) in
      if unstable then Feedback.append text "files are still changing" else text

let early t changes =
  match t.graph with
  | None -> fun _ _ _ _ -> None
  | Some graph ->
      let changes = affected t graph changes in
      let identify = Feedback.identify () in
      fun pending frames (d : Diagnostic.t) left ->
        let key = identify d in
        if Ownership.mem t.ownership key then None
        else
          let pages = Impact.related graph d in
          let f = Ownership.assign ~born:(t.generation + 1) key d pages changes in
          Some
            (fun id ->
              let c = cursor t id in
              if (caused id f || (f.causes <> [] && mine t id c f)) && not (S.mem key c.seen) then (
                c.seen <- S.add key c.seen;
                let reached =
                  List.fold_left
                    (fun s (w, p) -> if List.mem id (W.owners w) then S.union s p else s)
                    S.empty changes
                in
                let mine paths = List.filter (fun p -> S.mem p reached) paths in
                let left =
                  match pending with None -> left | Some paths -> List.length (mine paths)
                in
                c.announced <- S.of_list (mine frames);
                Some (started t c (Feedback.early ~drawing:(S.elements c.announced) t.root d left)))
              else None)
