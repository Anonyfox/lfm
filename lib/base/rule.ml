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
let renames : (string, t) Hashtbl.t = Hashtbl.create 16

let rename old r =
  if not (Domain.is_main_domain ()) then invalid_arg ("Rule.rename: " ^ old ^ " outside start-up");
  ignore (Rule_id.v old);
  if Hashtbl.mem defined old then invalid_arg ("Rule.rename: " ^ old ^ " is still a rule");
  Hashtbl.replace renames old r

(* Rule IDs carried over (section 6). A retired ID has no rule to transfer its
   severity to. Even a close spelling can govern something quite different. *)
type resolution = Active of t | Renamed of t | Retired | Unknown

let resolve id =
  match find id with
  | Some r -> Active r
  | None -> (
      let name = Rule_id.to_string id in
      match Hashtbl.find_opt renames name with
      | Some r -> Renamed r
      | None -> (
          match name with
          | "links.literal" | "template.browser-data" | "release.browser" | "release.lighthouse"
          | "release.pending" | "release.validate" | "lighthouse.run" | "book.pdf"
          | "template.inactive" ->
              Retired
          | _ -> Unknown))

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
