open Lfm_base

type t = { name : string; set_by : string; third_party : bool; problems : string list }

(* RFC 6265bis caps an attribute value at 1024 bytes; Chrome warns past it
   (WarnAttributeValueExceedsMaxSize). *)
let max_attribute = 1024

let judge ~page ~set_by line =
  let parts = List.map String.trim (String.split_on_char ';' line) in
  let name =
    match parts with
    | pair :: _ -> (
        match String.index_opt pair '=' with
        | Some k -> String.trim (String.sub pair 0 k)
        | None -> pair)
    | [] -> ""
  in
  let attrs =
    List.filter_map
      (fun a ->
        match String.index_opt a '=' with
        | Some k ->
            Some
              ( String.lowercase_ascii (String.trim (String.sub a 0 k)),
                String.trim (String.sub a (k + 1) (String.length a - k - 1)) )
        | None when a <> "" -> Some (String.lowercase_ascii a, "")
        | None -> None)
      (match parts with _ :: rest -> rest | [] -> [])
  in
  let has k = List.mem_assoc k attrs in
  let problems =
    List.concat
      [
        (match List.assoc_opt "samesite" attrs with
        | Some v when String.lowercase_ascii v = "none" && not (has "secure") ->
            [ "SameSite=None without Secure, so Chrome rejects it" ]
        | _ -> []);
        List.filter_map
          (fun (k, v) ->
            if String.length v > max_attribute then
              Some (Printf.sprintf "its %s attribute is over %d bytes" k max_attribute)
            else None)
          attrs;
        (match List.assoc_opt "domain" attrs with
        | Some d when String.exists (fun c -> Char.code c > 127) d ->
            [ "a Domain that is not ASCII" ]
        | _ -> []);
      ]
  in
  { name; set_by = Href.href set_by; third_party = not (Psl.same_site page set_by); problems }

let issue c = c.third_party || c.problems <> []

(* ── Tests ── *)

let%test "third-party by site, not origin; Chrome's other cookie reasons" =
  let u s = Result.get_ok (Href.parse s) in
  let page = u "https://www.shop.dev/" in
  let j s by = judge ~page ~set_by:(u by) s in
  let own = j "a=1; Path=/; Secure" "https://cdn.shop.dev/x.js" in
  let other = j "id=7; SameSite=None; Secure" "https://tracker.example/p" in
  let insecure = j "b=2; SameSite=None" "https://www.shop.dev/" in
  let long = j ("c=3; Path=/" ^ String.make 1100 'x') "https://www.shop.dev/" in
  (not (issue own))
  && other.third_party && other.name = "id" && issue other
  && insecure.problems = [ "SameSite=None without Secure, so Chrome rejects it" ]
  && (not insecure.third_party)
  && long.problems = [ "its path attribute is over 1024 bytes" ]
