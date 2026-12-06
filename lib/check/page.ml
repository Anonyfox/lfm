type level = Off | On of Lfm_base.Severity.t

type t = {
  file : string;
  nodes : Lfm_html.Html.node list;
  at : (int -> Lfm_html.Html.at) option;
  bytes : string;
  url : string option;
  robots_header : string list;
  budget : string -> int option;
  level : Lfm_base.Rule_id.t -> level option;
}

let v ?at ?(level = fun _ -> None) ?url ?(robots_header = []) ?(budget = fun _ -> None) ~file ~bytes
    nodes =
  { file; nodes; at; bytes; url; robots_header; budget; level }
