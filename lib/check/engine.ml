open Lfm_base

type t = {
  checks : Check.t array;
  every : int array;  (** Checks that visit every element. *)
  by_tag : int array array;  (** Per tag, the checks that visit it (besides [every]). *)
  explainers : (Rule_id.t list * (Diagnostic.t -> bool)) list;
      (** The checks whose findings explain others: their rules, and which findings they explain. *)
}

let plan checks =
  let checks = Array.of_list checks in
  let names = Hashtbl.create 64 in
  Array.iter
    (fun (c : Check.t) ->
      if Hashtbl.mem names c.name then invalid_arg ("Engine.plan: two checks named " ^ c.name);
      Hashtbl.replace names c.name ())
    checks;
  let indices p =
    Array.of_list
      (List.filter_map Fun.id
         (Array.to_list (Array.mapi (fun i c -> if p c then Some i else None) checks)))
  in
  {
    checks;
    every = indices (fun c -> c.on = Check.Every);
    by_tag =
      Array.init Tag.count (fun t ->
          indices (fun c ->
              match c.on with
              | Check.Tags ts -> List.exists (fun x -> Tag.to_int x = t) ts
              | _ -> false));
    explainers =
      Array.to_list checks
      |> List.filter_map (fun (c : Check.t) ->
          Option.map (fun ex -> (List.map Rule.id c.rules, ex)) c.explains);
  }

(* One root cause, one finding: a finding of a check that explains others takes the warnings it
   explains into its fix, as what they say is missing. Errors are never folded away. *)
let fold e findings =
  let explainers = e.explainers in
  if explainers = [] then findings
  else
    let causes =
      List.filter_map
        (fun (d : Diagnostic.t) ->
          List.find_map
            (fun (ids, ex) -> if List.mem d.rule ids then Some (d, ex) else None)
            explainers)
        findings
    in
    if causes = [] then findings
    else
      let explained (d : Diagnostic.t) =
        d.severity = Severity.Warning
        && List.exists (fun ((c : Diagnostic.t), ex) -> c != d && ex d) causes
      in
      List.filter_map
        (fun (d : Diagnostic.t) ->
          if explained d then None
          else
            match List.find_opt (fun (c, _) -> c == d) causes with
            | Some (_, ex) -> (
                match
                  List.filter
                    (fun f -> f != d && f.Diagnostic.severity = Severity.Warning && ex f)
                    findings
                with
                | [] -> Some d
                | mine ->
                    Some
                      {
                        d with
                        fix =
                          d.fix ^ " Missing in the initial HTML: "
                          ^ String.concat " " (List.map (fun (f : Diagnostic.t) -> f.message) mine);
                      })
            | None -> Some d)
        findings

let run_ctx e (page : Page.t) =
  let ctx = Ctx.make page in
  let dom = Ctx.dom ctx in
  let n = Array.length e.checks in
  (* A failed check is reported once, and is not asked again on this page. *)
  let failed = Array.make n false in
  let fail i ex =
    failed.(i) <- true;
    Ctx.report ctx Base_rules.internal
      (Printf.sprintf "The check %s failed on this page: %s." e.checks.(i).name
         (Printexc.to_string ex))
      ~fix:"Report this to lfm with the page; the other checks ran."
  in
  let visitors =
    Array.mapi
      (fun i (c : Check.t) ->
        if List.exists (Ctx.enabled ctx) c.rules then (
          match Prof.tally c.name (fun () -> c.start ctx) with
          | v -> Some v
          | exception ex ->
              fail i ex;
              None)
        else None)
      e.checks
  in
  (* The hot loop: every element of every page. Plain index loops, nothing allocated per element. *)
  let visit i el =
    if not (Array.unsafe_get failed i) then
      match Array.unsafe_get visitors i with
      | Some v -> (
          try if Prof.on then Prof.tally e.checks.(i).name (fun () -> v.visit el) else v.visit el
          with ex -> fail i ex)
      | None -> ()
  in
  let every = e.every in
  for el = 0 to Dom.length dom - 1 do
    for k = 0 to Array.length every - 1 do
      visit (Array.unsafe_get every k) el
    done;
    let tagged = e.by_tag.(Tag.to_int (Dom.tag dom el)) in
    for k = 0 to Array.length tagged - 1 do
      visit (Array.unsafe_get tagged k) el
    done
  done;
  Array.iteri
    (fun i v ->
      match v with
      | Some (v : Check.visitor) when not failed.(i) -> (
          try Prof.tally e.checks.(i).name v.finish with ex -> fail i ex)
      | _ -> ())
    visitors;
  (fold e (Ctx.findings ctx), ctx)

let run e page = fst (run_ctx e page)

let%fixture run_all ?(par = Lfm_par.sequential) e pages =
  List.concat (Lfm_par.map par (run e) pages)

(* ── Tests ── *)

let%fixture rule id =
  match Rule.find (Rule_id.v id) with Some r -> r | None -> Rule.define id "Only for these tests."

let%fixture page ?level s =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ] with
  | Ok [ ((), Ok d) ] -> Page.v ?level ~file:"p.html" ~bytes:s d.nodes
  | _ -> failwith "parse"

let%fixture messages ds = List.map (fun (d : Diagnostic.t) -> d.message) ds

let%test "one walk dispatches each element to the checks that asked for it, in order" =
  let r = rule "test.engine-a" in
  let e =
    plan
      [
        Check.each "links" ~media:Check.Both [ r ] ~tags:[ "a" ] (fun c i ->
            Ctx.report c r ~el:i ("a " ^ Dom.text (Ctx.dom c) i) ~fix:"f");
        Check.elements "count" ~media:Check.Both [ r ] (fun c ->
            let n = ref 0 in
            {
              visit = (fun _ -> incr n);
              finish = (fun () -> Ctx.report c r (string_of_int !n) ~fix:"f");
            });
        Check.page "whole" ~media:Check.Both [ r ] (fun c -> Ctx.report c r "page" ~fix:"f");
      ]
  in
  messages (run e (page "<a>1</a><p><a>2</a></p>")) = [ "a 1"; "a 2"; "6"; "page" ]

let%test "a check whose rules are all off does not start; one with a rule on does" =
  let a = rule "test.engine-off" and b = rule "test.engine-on" in
  let started = ref [] in
  let e =
    plan
      [
        Check.page "off" ~media:Check.Both [ a ] (fun _ -> started := "off" :: !started);
        Check.page "mixed" ~media:Check.Both [ a; b ] (fun _ -> started := "mixed" :: !started);
      ]
  in
  let level id = if id = Rule.id a then Some Page.Off else None in
  ignore (run e (page ~level "<p>"));
  !started = [ "mixed" ]

let%test "a failing check is one lfm.internal finding; the others still report" =
  let r = rule "test.engine-fail" in
  let e =
    plan
      [
        Check.each "boom" ~media:Check.Both [ r ] ~tags:[ "p" ] (fun _ _ -> failwith "bug");
        Check.each "fine" ~media:Check.Both [ r ] ~tags:[ "p" ] (fun c i ->
            Ctx.report c r ~el:i "ok" ~fix:"f");
      ]
  in
  match run e (page "<p>1<p>2") with
  | [ a; b; c ] ->
      a.rule = Rule.id Base_rules.internal
      && Text.contains a.message "boom" && b.message = "ok" && c.message = "ok"
  | _ -> false

let%test "checks are named once; their tags exist" =
  let r = rule "test.engine-names" in
  (match
     plan
       [
         Check.page "x" ~media:Check.Both [ r ] ignore;
         Check.page "x" ~media:Check.Both [ r ] ignore;
       ]
   with
    | exception Invalid_argument _ -> true
    | _ -> false)
  &&
  match Check.each "t" ~media:Check.Both [ r ] ~tags:[ "dvi" ] (fun _ _ -> ()) with
  | exception Invalid_argument _ -> true
  | _ -> false

let%test "pages run in parallel give what they give in turn [budget 300ms: pool start]" =
  let r = rule "test.engine-par" in
  let e =
    plan
      [
        Check.each "p" ~media:Check.Both [ r ] ~tags:[ "p" ] (fun c i ->
            Ctx.report c r ~el:i (Dom.text (Ctx.dom c) i) ~fix:"f");
      ]
  in
  let pages = List.init 50 (fun i -> page (Printf.sprintf "<p>%d<p>%d" i (i * 2))) in
  run_all e pages = Lfm_par.run ~domains:4 (fun par -> run_all ~par e pages)
