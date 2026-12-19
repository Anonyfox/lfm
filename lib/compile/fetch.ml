open Lfm_base

(* Where distributions keep their bundle (Debian and Ubuntu, Fedora and RHEL, openSUSE, Alpine). *)
let bundles =
  [
    "/etc/ssl/certs/ca-certificates.crt";
    "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem";
    "/etc/ssl/ca-bundle.pem";
    "/etc/ssl/cert.pem";
  ]

(* macOS keeps its roots in keychains; [security] exports them as PEM. The second holds roots an
   administrator added (a company's proxy). *)
let security = "/usr/bin/security"

let keychains =
  [
    "/System/Library/Keychains/SystemRootCertificates.keychain";
    "/Library/Keychains/System.keychain";
  ]

let exported keychain =
  match
    Unix.open_process_args_in security [| security; "find-certificate"; "-a"; "-p"; keychain |]
  with
  | exception Unix.Unix_error _ -> None
  | ic -> (
      let pem = In_channel.input_all ic in
      match Unix.close_process_in ic with Unix.WEXITED 0 -> Some pem | _ -> None)

(* None found is the engine's error for each file fetched over HTTPS. *)
let roots =
  Shared.once (fun () ->
      match
        List.find_map
          (fun k ->
            match Sys.getenv_opt k with Some f when String.trim f <> "" -> Some f | _ -> None)
          [ "SSL_CERT_FILE"; "NIX_SSL_CERT_FILE" ]
      with
      | Some file -> Option.value ~default:"" (Fs.read file)
      | None ->
          if Sys.file_exists security then String.concat "\n" (List.filter_map exported keychains)
          else Option.value ~default:"" (List.find_map Fs.read bundles))

let get ?per_file ?timeout urls = Lfm_native.Http.get ~roots ?per_file ?timeout urls
