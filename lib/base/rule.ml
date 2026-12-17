type t = {
  id : Rule_id.t;
  severity : Severity.t;
  summary : string;
  help : string option;
  fixed : bool;
}

let defined : (string, t) Hashtbl.t = Hashtbl.create 64

let define id ?(severity = Severity.Error) ?(fixed = false) ?help summary =
  (* The catalogue is written only while modules initialise, on the main domain; once work runs on
     several domains it is only read. *)
  if not (Domain.is_main_domain ()) then invalid_arg ("Rule.define: " ^ id ^ " outside start-up");
  let rid = Rule_id.v id in
  if Hashtbl.mem defined id then invalid_arg ("Rule.define: " ^ id ^ " is defined twice");
  if String.trim summary = "" then invalid_arg ("Rule.define: " ^ id ^ " has no summary");
  (match help with
  | Some h when String.trim h = "" -> invalid_arg ("Rule.define: " ^ id ^ " has an empty help")
  | _ -> ());
  let r = { id = rid; severity; summary; help; fixed } in
  Hashtbl.replace defined id r;
  r

let id r = r.id
let summary r = r.summary
let severity r = r.severity
let help r = r.help
let fixed r = r.fixed

(* Constant time: findings and config checks ask while pages compile in parallel, and the table is
   only read by then. *)
let find id = Hashtbl.find_opt defined (Rule_id.to_string id)

(* What became of a former rule ID: the rules that took it over (each takes a level config gives it),
   or why it went. *)
type former = Now of t list | Gone of string

let former_ids : (string, former) Hashtbl.t = Hashtbl.create 64

let succeed old f =
  if not (Domain.is_main_domain ()) then invalid_arg ("Rule: " ^ old ^ " recorded outside start-up");
  ignore (Rule_id.v old);
  if Hashtbl.mem defined old then invalid_arg ("Rule: " ^ old ^ " is still a rule");
  Hashtbl.replace former_ids old f

let rename old r = succeed old (Now [ r ])

let split old rs =
  if List.length rs < 2 then invalid_arg ("Rule.split: " ^ old ^ " needs two rules or more");
  succeed old (Now rs)

let retire old ~why = succeed old (Gone why)

(* Rule IDs carried over (section 6). A retired ID has no rule to transfer its
   severity to. Even a close spelling can govern something quite different. *)
type resolution = Active of t | Renamed of t list | Retired of string | Unknown

let resolve id =
  match find id with
  | Some r -> Active r
  | None -> (
      match Hashtbl.find_opt former_ids (Rule_id.to_string id) with
      | Some (Now rs) -> Renamed rs
      | Some (Gone why) -> Retired why
      | None -> Unknown)

let formers () =
  Hashtbl.fold (fun k f acc -> (k, f) :: acc) former_ids []
  |> List.sort (fun (a, _) (b, _) -> compare a b)

let catalogue () =
  Hashtbl.fold (fun _ r acc -> r :: acc) defined []
  |> List.sort (fun a b -> compare (Rule_id.to_string a.id) (Rule_id.to_string b.id))

let at_level severity r ?at message ~fix : Diagnostic.t =
  { rule = r.id; severity; location = at; message; fix }

let report r ?at message ~fix = at_level r.severity r ?at message ~fix

let at r ?line ?column file message ~fix =
  report r ~at:(Diagnostic.file ?line ?column file) message ~fix

let%test "a rule is defined once; a finding carries its ID and severity" =
  let r = define "test.rule-once" ~severity:Severity.Warning "Only for this test." in
  let d = at r "f.html" ~line:3 "m" ~fix:"f" in
  (match define "test.rule-once" "Again." with exception Invalid_argument _ -> true | _ -> false)
  && d.severity = Severity.Warning
  && d.location = Some { file = "f.html"; at = Some { line = 3; column = 1 } }
  && List.memq r (catalogue ())
  && (not (fixed r))
  && fixed (define "test.rule-fixed" ~fixed:true "Only for this test.")
