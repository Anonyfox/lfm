use super::*;
use rustls::ServerConfig;
use rustls::pki_types::PrivateKeyDer;
use std::net::TcpListener;

/// A server on a loopback port answering each request by its path, until the test ends; `None`
/// never answers.
fn serve(handler: fn(&str) -> Option<&'static str>) -> String {
    let l = TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}", l.local_addr().unwrap());
    std::thread::spawn(move || {
        for s in l.incoming() {
            let Ok(mut s) = s else { continue };
            std::thread::spawn(move || {
                let mut r = BufReader::new(s.try_clone().unwrap());
                let first = read_head(&mut r);
                let path = first.split(' ').nth(1).unwrap_or("/").to_string();
                match handler(&path) {
                    Some(answer) => {
                        let _ = s.write_all(answer.as_bytes());
                    }
                    None => std::thread::sleep(Duration::from_secs(5)),
                }
            });
        }
    });
    base
}

/// A request's first line, its headers read past.
fn read_head(r: &mut impl BufRead) -> String {
    let mut first = String::new();
    let _ = r.read_line(&mut first);
    let mut h = String::new();
    while r.read_line(&mut h).is_ok_and(|n| n > 2) {
        h.clear();
    }
    first.trim_end().to_string()
}

fn plain() -> Result<Arc<ClientConfig>, String> { Err("no TLS in this test".into()) }

#[test]
fn get_with_sized_and_chunked_bodies_redirects_headers_limits_and_failures() {
    let base = serve(|path| {
        Some(match path {
            "/page" => "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nX-Robots-Tag: noindex\r\nContent-Length: 5\r\n\r\nhello",
            "/chunked" => "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2;x=1\r\nde\r\n0\r\n\r\n",
            "/moved" => "HTTP/1.1 301 Moved\r\nLocation: /page\r\nSet-Cookie: hop=1; Secure\r\nContent-Length: 0\r\n\r\n",
            "/loop" => "HTTP/1.1 302 Found\r\nLocation: /loop\r\n\r\n",
            "/elsewhere" => "HTTP/1.1 302 Found\r\nLocation: ftp://x/\r\n\r\n",
            "/big" => "HTTP/1.1 200 OK\r\nContent-Length: 999999999\r\n\r\n",
            "/eof" => "HTTP/1.1 200 OK\r\n\r\nuntil the end",
            "/short" => "HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nshort",
            "/neg" => "HTTP/1.1 200 OK\r\nContent-Length: -1\r\n\r\nx",
            "/wrap" => "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n7fffffffffffffff\r\nx\r\n",
            "/junk" => "SSH-2.0-OpenSSH\r\n\r\n",
            "/slow" => return None,
            _ => "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n",
        })
    });
    let paths = ["/page", "/chunked", "/moved", "/loop", "/elsewhere", "/big", "/eof", "/short", "/nope", "/neg", "/wrap", "/junk", "/slow"];
    let mut urls: Vec<String> = paths.iter().map(|p| format!("{base}{p}")).collect();
    urls.push("ftp://x".into());
    let t = Instant::now();
    let got = fetch_all(&urls, &Limits { per_file: 8 << 20, timeout: 0.3 }, &plain(), &|_| None);
    assert!(t.elapsed() < Duration::from_secs(2), "the slow file held the batch");
    let body = |i: usize| got[i].body.clone();
    assert_eq!(body(0), Ok(b"hello".to_vec()));
    let header = |i: usize, k: &str| got[i].headers.iter().filter(|(n, _)| n == k).map(|(_, v)| v.clone()).collect::<Vec<_>>();
    assert_eq!((got[0].status, header(0, "x-robots-tag"), header(0, "content-type")), (200, vec!["noindex".to_string()], vec!["text/html; charset=utf-8".to_string()]));
    assert_eq!(body(1), Ok(b"abcde".to_vec()));
    assert_eq!(body(2), Ok(b"hello".to_vec()));
    assert!(got[2].final_url.ends_with("/page"));
    // The redirect's cookie, with the URL that set it.
    assert_eq!(got[2].cookies, vec![(format!("{base}/moved"), "hop=1; Secure".to_string())]);
    assert_eq!(body(3), Err("it redirects more than 5 times".into()));
    assert_eq!(body(4), Err("it redirects to \"ftp://x/\", which is not an http(s) URL".into()));
    assert_eq!(body(5), Err("it is larger than the 8 MiB lfm check reads per file".into()));
    assert_eq!(body(6), Ok(b"until the end".to_vec()));
    assert_eq!(body(7), Err("the connection closed before the answer ended".into()));
    assert_eq!(got[8].status, 404);
    // A hostile length is an error of that file, never a crash of the batch.
    assert!(body(9).is_err() && body(10).is_err());
    assert_eq!(body(11), Err("the server answered \"SSH-2.0-OpenSSH\", not HTTP".into()));
    assert_eq!(body(12), Err("no answer within 0 s".into()));
    assert_eq!(body(13), Err("ftp://x is not an http(s) URL".into()));
}

#[test]
fn a_proxy_tunnels_the_request_and_no_proxy_skips_it() {
    // A proxy that opens the tunnel and answers the request sent through it itself; the target
    // host does not resolve, so only the tunnel can reach it.
    let l = TcpListener::bind("127.0.0.1:0").unwrap();
    let proxy_url = Url::parse(&format!("http://{}", l.local_addr().unwrap())).unwrap();
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let (mut s, _) = l.accept().unwrap();
        let mut r = BufReader::new(s.try_clone().unwrap());
        let connect = read_head(&mut r);
        s.write_all(b"HTTP/1.1 200 Connection established\r\n\r\n").unwrap();
        let get = read_head(&mut r);
        s.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok").unwrap();
        tx.send((connect, get)).unwrap();
    });
    let limits = Limits { per_file: 1 << 20, timeout: 2. };
    let got = fetch_all(&["http://example.invalid/a?b=1".into()], &limits, &plain(), &|_| Some(proxy_url.clone()));
    assert_eq!(got[0].body, Ok(b"ok".to_vec()));
    assert_eq!(rx.recv().unwrap(), ("CONNECT example.invalid:80 HTTP/1.1".into(), "GET /a?b=1 HTTP/1.1".into()));
    let refused = serve(|_| Some("HTTP/1.1 403 Forbidden\r\n\r\n"));
    let r = fetch_all(&["http://example.invalid/".into()], &limits, &plain(), &|_| Some(Url::parse(&refused).unwrap()));
    assert_eq!(r[0].body, Err("the proxy refused the tunnel (HTTP 403)".into()));
    let env = |k: &str| match k {
        "HTTPS_PROXY" => Some("proxy.local:3128".to_string()),
        "NO_PROXY" => Some("internal.dev, .corp".to_string()),
        _ => None,
    };
    let at = |u: &str| proxy(&Url::parse(u).unwrap(), &env).map(|p| p.to_string());
    assert_eq!(at("https://lfm.cash/"), Some("http://proxy.local:3128/".into()));
    assert_eq!(at("https://internal.dev/"), None);
    assert_eq!(at("https://a.internal.dev/"), None);
    assert_eq!(at("https://x.corp/"), None);
    assert_eq!(at("http://lfm.cash/"), None);
}

/// An HTTPS server for localhost and 127.0.0.1, its certificate issued by `root.pem`. It closes
/// without TLS's close_notify, as many servers do.
fn serve_tls() -> u16 {
    let cert = CertificateDer::pem_slice_iter(include_bytes!("leaf.pem")).collect::<Result<Vec<_>, _>>().unwrap();
    let key = PrivateKeyDer::from_pem_slice(include_bytes!("leaf-key.pem")).unwrap();
    let config = Arc::new(
        ServerConfig::builder_with_provider(provider())
            .with_safe_default_protocol_versions()
            .unwrap()
            .with_no_client_auth()
            .with_single_cert(cert, key)
            .unwrap(),
    );
    let l = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = l.local_addr().unwrap().port();
    std::thread::spawn(move || {
        for s in l.incoming() {
            let Ok(s) = s else { continue };
            let config = config.clone();
            std::thread::spawn(move || {
                let mut t = rustls::StreamOwned::new(rustls::ServerConnection::new(config).unwrap(), s);
                let mut r = BufReader::new(&mut t);
                let first = read_head(&mut r);
                if first.is_empty() {
                    return;
                }
                let answer: &[u8] = if first.contains("/eof") { b"HTTP/1.1 200 OK\r\n\r\nto the end" } else { b"HTTP/1.1 200 OK\r\nContent-Length: 6\r\n\r\nsecret" };
                let _ = t.write_all(answer);
                let _ = t.flush();
            });
        }
    });
    port
}

#[test]
fn https_with_the_roots_given_and_only_those() {
    let port = serve_tls();
    let urls = [format!("https://localhost:{port}/"), format!("https://127.0.0.1:{port}/eof")];
    let limits = Limits { per_file: 1 << 20, timeout: 5. };
    let trusted = fetch_all(&urls, &limits, &config(include_bytes!("root.pem")), &|_| None);
    assert_eq!(trusted[0].body, Ok(b"secret".to_vec()));
    assert_eq!(trusted[1].body, Ok(b"to the end".to_vec()));
    let other = fetch_all(&urls[..1], &limits, &config(include_bytes!("other-root.pem")), &|_| None);
    assert_eq!(other[0].body, Err("its certificate is not valid here (expired, self-signed, or for another host)".into()));
    // Without roots, an https URL is that file's error.
    assert!(config(b"").is_err());
    let none = fetch_all(&urls[..1], &limits, &config(b""), &|_| None);
    assert_eq!(none[0].body, Err("the system's root certificates cannot be read".into()));
}
