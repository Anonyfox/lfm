(* lfm compile, end to end (section 7): each target discovered, targets in one site merged into one
   run, the site locked, compiled, published when it has no errors, and its image cache swept after a
   full build. *)
open Lfm_base
open Lfm_site

type summary = {
  pages : int;
  findings : Diagnostic.t list;
  published : string list;
  encoded : int;
  seconds : float;
}

let no_work = { pages = 0; findings = []; published = []; encoded = 0; seconds = 0. }

let add a b =
  {
    pages = a.pages + b.pages;
    findings = a.findings @ b.findings;
    published = a.published @ b.published;
    encoded = a.encoded + b.encoded;
    seconds = a.seconds +. b.seconds;
  }

(* Two targets in one site would compile it twice: each site, or standalone page, runs once, with the
   union of the targets' scopes. Order follows the first mention. *)
let projects targets =
  let found = Hashtbl.create 4 in
  let keys =
    List.mapi
      (fun i target ->
        let r = Prof.stage "discover" (fun () -> Discover.discover Project.fs target) in
        let key = match r with Ok (Site { root; _ }) -> `Site root | _ -> `Target i in
        (match (Hashtbl.find_opt found key, r) with
        | Some (Ok (Discover.Site { root; pages; scope; components })), Ok (Site more) ->
            Hashtbl.replace found key
              (Ok
                 (Discover.Site
                    { root; pages; components; scope = List.sort_uniq compare (scope @ more.scope) }))
        | _ -> Hashtbl.replace found key r);
        key)
      targets
  in
  (* Each project once, in the order of its first target. *)
  List.fold_left (fun seen k -> if List.mem k seen then seen else k :: seen) [] keys
  |> List.rev_map (Hashtbl.find found)

let one ~par ~on_wait project =
  let root = match project with Discover.Site { root; _ } -> root | Standalone p -> p.dir in
  let run () =
    let r = Build.compile ~par project in
    let summary =
      {
        pages = r.pages;
        findings = r.findings;
        published = [];
        encoded = r.images.encoded;
        seconds = r.images.seconds;
      }
    in
    if List.exists (fun (d : Diagnostic.t) -> d.severity = Severity.Error) r.findings then summary
    else
      let dir = Build.output_dir project in
      match
        Prof.stage "publish" (fun () -> Publish.publish ~par ~keep_rest:r.partial ~dir r.outputs)
      with
      | Ok () ->
          (* After a full build, the cache keeps only what this site uses (6.3). *)
          if not r.partial then Media.sweep ~cache:r.images.cache ~used:r.images.used;
          { summary with published = [ dir ] }
      | Error e ->
          {
            summary with
            findings =
              summary.findings
              @ [
                  Rule.report Compile_rules.failed
                    ("Could not write the output: " ^ e)
                    ~fix:"Check that the folder is writable.";
                ];
          }
  in
  match Lock.with_lock ~root ~on_wait run with
  | Ok s -> s
  | Error e ->
      {
        no_work with
        findings =
          [
            Rule.report Compile_rules.failed e
              ~fix:
                "Wait for it to finish, or stop it; a lock left by a finished process is taken \
                 over.";
          ];
      }

let targets ?(par = Lfm_par.sequential) ?(on_wait = ignore) targets =
  List.fold_left
    (fun acc p ->
      add acc
        (match p with
        | Ok project -> one ~par ~on_wait project
        | Error ds -> { no_work with findings = ds }))
    no_work (projects targets)
