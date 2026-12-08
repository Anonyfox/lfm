type file = { src : string; stamp : Lfm_base.Fs.stamp option }
type body = Bytes of string | Link of file | Copy of file
type t = { path : string; body : body }

let file src = { src; stamp = Lfm_base.Fs.stamp src }

let unchanged ?(linked = false) f =
  match (f.stamp, Lfm_base.Fs.stamp f.src) with
  | Some was, Some now -> if linked then { now with ctime = was.ctime } = was else now = was
  | _ -> false

let read = function Bytes b -> Some b | Copy f | Link f -> Lfm_base.Fs.read f.src
let assets = "_assets"
let asset name = assets ^ "/" ^ name
