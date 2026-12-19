//! The fetcher behind `lfm check <url>`, the tools' URL inputs and `lfm paper cite` (design section 7):
//! HTTP/1.1 GET, one request per connection, over TLS 1.2 and 1.3 with rustls and ring. The trust
//! roots come in the request, as PEM: the caller reads the system's, so this engine touches no file.
//! Proxies come from HTTPS_PROXY or HTTP_PROXY (a CONNECT tunnel), and NO_PROXY is honoured.
//!
//! Limits: at most 5 redirects, `per_file` bytes a file and `timeout` seconds a file, the name lookup
//! included; 8 files at a time. A failure is that file's error, never the batch's.
use crate::util::{Blob, Frame, Writer};
use rustls::pki_types::pem::PemObject;
use rustls::pki_types::{CertificateDer, ServerName};
use rustls::{ClientConfig, ClientConnection, RootCertStore, StreamOwned};
use serde::{Deserialize, Serialize};
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{IpAddr, SocketAddr, TcpStream, ToSocketAddrs};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, mpsc};
use std::time::{Duration, Instant};
use url::{Host, Url};

const USER_AGENT: &str = "lfm-check (+https://lfm.cash)";
const AT_ONCE: usize = 8;
const REDIRECTS: usize = 5;
/// The longest status or header line read, and the most header bytes of one answer.
const LINE: usize = 1 << 16;
const HEADERS: usize = 1 << 20;

#[derive(Deserialize)]
struct Request {
    urls: Vec<String>,
    per_file: usize,
    timeout: f64,
    roots_blob: Blob,
}

#[derive(Serialize)]
struct Answer {
    files: Vec<File>,
}

#[derive(Serialize)]
struct File {
    #[serde(rename = "final")]
    final_url: String,
    status: u16,
    headers: Vec<(String, String)>,
    cookies: Vec<(String, String)>,
    #[serde(skip_serializing_if = "Option::is_none")]
    body_blob: Option<Blob>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

/// What one URL gave: its answer after redirects, or why there is none. `headers`: the final
/// answer's, names lowercased, in order; `cookies`: every Set-Cookie line on the way, each with the
/// URL that set it (a redirect sets cookies too).
#[derive(Debug)]
struct Fetched {
    final_url: String,
    status: u16,
    headers: Vec<(String, String)>,
    cookies: Vec<(String, String)>,
    body: Result<Vec<u8>, String>,
}

impl Default for Fetched {
    fn default() -> Self { Fetched { final_url: String::new(), status: 0, headers: Vec::new(), cookies: Vec::new(), body: Err(String::new()) } }
}

pub fn get(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    let tls = config(frame.blob(req.roots_blob)?);
    let limits = Limits { per_file: req.per_file, timeout: req.timeout };
    let got = fetch_all(&req.urls, &limits, &tls, &|u: &Url| proxy(u, &env));
    let mut w = Writer::default();
    let files = got
        .iter()
        .map(|f| {
            let (body_blob, error) = match &f.body {
                Ok(b) => (Some(w.place(b.len())), None),
                Err(e) => (None, Some(e.clone())),
            };
            File { final_url: f.final_url.clone(), status: f.status, headers: f.headers.clone(), cookies: f.cookies.clone(), body_blob, error }
        })
        .collect();
    w.finish(&Answer { files }, got.iter().filter_map(|f| f.body.as_deref().ok()))
}

struct Limits {
    per_file: usize,
    timeout: f64,
}

/// The client's TLS setup from the PEM roots, or why there is none: answered per file, so a batch of
/// plain-HTTP URLs never needs it.
fn config(pem: &[u8]) -> Result<Arc<ClientConfig>, String> {
    let mut roots = RootCertStore::empty();
    let (added, _) = roots.add_parsable_certificates(CertificateDer::pem_slice_iter(pem).filter_map(Result::ok));
    if added == 0 {
        return Err("the system's root certificates cannot be read".into());
    }
    let c = ClientConfig::builder_with_provider(provider())
        .with_safe_default_protocol_versions()
        .map_err(|e| format!("TLS cannot be set up: {e}"))?
        .with_root_certificates(roots)
        .with_no_client_auth();
    Ok(Arc::new(c))
}

/// ring's cryptography. rustls marks it deprecated because ring has no post-quantum key exchange,
/// which guards a recording of today's traffic against a future quantum computer; lfm fetches public
/// pages to check them, so there is nothing such a recording could reveal. ring builds from portable
/// C and assembly with no build tools beyond a C compiler, on every platform lfm ships for.
#[allow(deprecated)]
fn provider() -> Arc<rustls::crypto::CryptoProvider> { Arc::new(rustls::crypto::ring::default_provider()) }

/// Every URL, answered in order, at most `AT_ONCE` at a time.
fn fetch_all(urls: &[String], limits: &Limits, tls: &Result<Arc<ClientConfig>, String>, via: &(dyn Fn(&Url) -> Option<Url> + Sync)) -> Vec<Fetched> {
    let next = AtomicUsize::new(0);
    let done: Mutex<Vec<(usize, Fetched)>> = Mutex::new(Vec::with_capacity(urls.len()));
    std::thread::scope(|s| {
        for _ in 0..urls.len().min(AT_ONCE) {
            s.spawn(|| loop {
                let i = next.fetch_add(1, Ordering::Relaxed);
                let Some(url) = urls.get(i) else { break };
                let one = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| fetch(url, limits, tls, via)))
                    .unwrap_or_else(|p| Fetched { body: Err(format!("the answer could not be read: {}", crate::util::panic_message(&*p))), ..Fetched::default() });
                crate::util::lock(&done).push((i, one));
            });
        }
    });
    let mut all = done.into_inner().unwrap_or_else(|e| e.into_inner());
    all.sort_unstable_by_key(|(i, _)| *i);
    all.into_iter().map(|(_, f)| f).collect()
}

/// Why a file has no answer.
enum Fail {
    Timeout,
    Said(String),
}

impl From<String> for Fail {
    fn from(s: String) -> Self { Fail::Said(s) }
}

impl From<io::Error> for Fail {
    fn from(e: io::Error) -> Self {
        if let Some(t) = e.get_ref().and_then(|i| i.downcast_ref::<rustls::Error>()) {
            return Fail::Said(match t {
                rustls::Error::InvalidCertificate(_) => "its certificate is not valid here (expired, self-signed, or for another host)".into(),
                t => format!("TLS failed: {t}"),
            });
        }
        match e.kind() {
            io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock => Fail::Timeout,
            io::ErrorKind::UnexpectedEof => Fail::Said("the connection closed before the answer ended".into()),
            io::ErrorKind::ConnectionRefused => Fail::Said("the server refused the connection".into()),
            io::ErrorKind::ConnectionReset => Fail::Said("the server reset the connection".into()),
            _ => Fail::Said(format!("the connection failed: {e}")),
        }
    }
}

fn fetch(url: &str, limits: &Limits, tls: &Result<Arc<ClientConfig>, String>, via: &dyn Fn(&Url) -> Option<Url>) -> Fetched {
    let u = match Url::parse(url.trim()) {
        Ok(u) if is_http(&u) => u,
        _ => return Fetched { body: Err(format!("{url} is not an http(s) URL")), ..Fetched::default() },
    };
    let end = Instant::now() + Duration::from_secs_f64(limits.timeout.max(0.));
    let mut cookies = Vec::new();
    let go = || -> Result<Fetched, Fail> {
        let mut u = u;
        for hops in 0.. {
            let (status, headers, body) = request(&u, end, limits.per_file, tls, via(&u))?;
            cookies.extend(headers.iter().filter(|(n, _)| n == "set-cookie").map(|(_, v)| (u.to_string(), v.clone())));
            let header = |k: &str| headers.iter().find(|(n, _)| n == k).map(|(_, v)| v.as_str());
            match (status, header("location")) {
                (301 | 302 | 303 | 307 | 308, Some(loc)) => {
                    if hops >= REDIRECTS {
                        return Err(format!("it redirects more than {REDIRECTS} times").into());
                    }
                    u = match u.join(loc) {
                        Ok(next) if is_http(&next) => next,
                        _ => return Err(format!("it redirects to {}, which is not an http(s) URL", quote(loc)).into()),
                    };
                }
                _ => {
                    return Ok(Fetched { final_url: u.to_string(), status, headers, cookies: std::mem::take(&mut cookies), body: Ok(body) });
                }
            }
        }
        unreachable!()
    };
    go().unwrap_or_else(|f| Fetched {
        body: Err(match f {
            Fail::Timeout => format!("no answer within {:.0} s", limits.timeout),
            Fail::Said(s) => s,
        }),
        ..Fetched::default()
    })
}

fn is_http(u: &Url) -> bool { matches!(u.scheme(), "http" | "https") && u.host().is_some() }

/// The host as a name to look up or an address, without IPv6's brackets.
fn bare_host(u: &Url) -> String {
    match u.host() {
        Some(Host::Domain(d)) => d.to_string(),
        Some(Host::Ipv4(a)) => a.to_string(),
        Some(Host::Ipv6(a)) => a.to_string(),
        None => String::new(),
    }
}

fn port(u: &Url) -> u16 { u.port_or_known_default().unwrap_or(80) }

fn left(end: Instant) -> Result<Duration, Fail> {
    end.checked_duration_since(Instant::now()).filter(|d| !d.is_zero()).ok_or(Fail::Timeout)
}

/// The host's addresses. A lookup cannot be cancelled, so it runs on a thread of its own that is
/// left to finish when the time is up.
fn resolve(u: &Url, end: Instant) -> Result<Vec<SocketAddr>, Fail> {
    let p = port(u);
    match u.host() {
        Some(Host::Ipv4(a)) => return Ok(vec![SocketAddr::new(IpAddr::V4(a), p)]),
        Some(Host::Ipv6(a)) => return Ok(vec![SocketAddr::new(IpAddr::V6(a), p)]),
        _ => {}
    }
    let host = bare_host(u);
    let (tx, rx) = mpsc::channel();
    let name = host.clone();
    std::thread::spawn(move || {
        let _ = tx.send((name.as_str(), p).to_socket_addrs().map(|a| a.collect::<Vec<_>>()));
    });
    match rx.recv_timeout(left(end)?) {
        Ok(Ok(a)) if !a.is_empty() => Ok(a),
        Ok(_) => Err(format!("{host} does not resolve").into()),
        Err(_) => Err(Fail::Timeout),
    }
}

/// A socket whose every read and write ends by the file's deadline.
struct Timed {
    socket: TcpStream,
    end: Instant,
}

impl Timed {
    fn wait(&self) -> io::Result<()> {
        let d = left(self.end).map_err(|_| io::Error::from(io::ErrorKind::TimedOut))?;
        self.socket.set_read_timeout(Some(d))?;
        self.socket.set_write_timeout(Some(d))
    }
}

impl Read for Timed {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        self.wait()?;
        self.socket.read(buf)
    }
}

impl Write for Timed {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        self.wait()?;
        self.socket.write(buf)
    }
    fn flush(&mut self) -> io::Result<()> { self.socket.flush() }
}

enum Conn {
    Plain(Timed),
    Tls(Box<StreamOwned<ClientConnection, Timed>>),
}

impl Read for Conn {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        match self {
            Conn::Plain(s) => s.read(buf),
            Conn::Tls(s) => s.read(buf),
        }
    }
}

impl Write for Conn {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        match self {
            Conn::Plain(s) => s.write(buf),
            Conn::Tls(s) => s.write(buf),
        }
    }
    fn flush(&mut self) -> io::Result<()> {
        match self {
            Conn::Plain(s) => s.flush(),
            Conn::Tls(s) => s.flush(),
        }
    }
}

fn connect(to: &Url, end: Instant) -> Result<Timed, Fail> {
    let mut last = None;
    for a in resolve(to, end)? {
        match TcpStream::connect_timeout(&a, left(end)?) {
            Ok(socket) => {
                let _ = socket.set_nodelay(true);
                return Ok(Timed { socket, end });
            }
            Err(e) => last = Some(e),
        }
    }
    Err(last.map_or(Fail::Timeout, Fail::from))
}

type Headers = Vec<(String, String)>;

/// One GET: status, headers and body (empty for a redirect, which is not read).
fn request(u: &Url, end: Instant, per_file: usize, tls: &Result<Arc<ClientConfig>, String>, via: Option<Url>) -> Result<(u16, Headers, Vec<u8>), Fail> {
    let host = u.host_str().unwrap_or("");
    let mut socket = connect(via.as_ref().unwrap_or(u), end)?;
    // Through a proxy, a tunnel to the server first.
    if via.is_some() {
        let p = port(u);
        socket.write_all(format!("CONNECT {host}:{p} HTTP/1.1\r\nHost: {host}:{p}\r\nUser-Agent: {USER_AGENT}\r\n\r\n").as_bytes())?;
        let mut r = BufReader::new(socket);
        let (status, _) = head(&mut r)?;
        if status != 200 {
            return Err(format!("the proxy refused the tunnel (HTTP {status})").into());
        }
        if !r.buffer().is_empty() {
            return Err(Fail::Said("the proxy answered past the tunnel's opening".into()));
        }
        socket = r.into_inner();
    }
    let conn = if u.scheme() == "https" {
        let config = tls.as_ref().map_err(|e| Fail::Said(e.clone()))?;
        let name = ServerName::try_from(bare_host(u)).map_err(|_| Fail::Said(format!("{host} is not a host TLS can name")))?;
        let c = ClientConnection::new(config.clone(), name).map_err(|e| Fail::Said(format!("TLS failed: {e}")))?;
        Conn::Tls(Box::new(StreamOwned::new(c, socket)))
    } else {
        Conn::Plain(socket)
    };
    let path = match u.query() {
        Some(q) => format!("{}?{q}", u.path()),
        None => u.path().to_string(),
    };
    let host_header = match u.port() {
        Some(p) => format!("{host}:{p}"),
        None => host.to_string(),
    };
    let mut r = BufReader::with_capacity(1 << 16, conn);
    r.get_mut().write_all(
        format!(
            "GET {path} HTTP/1.1\r\nHost: {host_header}\r\nUser-Agent: {USER_AGENT}\r\nAccept: text/html,application/xhtml+xml,*/*;q=0.8\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n"
        )
        .as_bytes(),
    )?;
    r.get_mut().flush()?;
    let (status, headers) = head(&mut r)?;
    let body = if (300..400).contains(&status) { Vec::new() } else { body(&mut r, &headers, per_file)? };
    Ok((status, headers, body))
}

/// A line without its CRLF; the end of the stream before one is an early close.
fn line(r: &mut impl BufRead) -> Result<String, Fail> {
    let mut buf = Vec::new();
    r.by_ref().take(LINE as u64 + 1).read_until(b'\n', &mut buf)?;
    if buf.last() != Some(&b'\n') {
        return Err(if buf.len() > LINE { Fail::Said("the answer exceeds what lfm check reads".into()) } else { io::Error::from(io::ErrorKind::UnexpectedEof).into() });
    }
    buf.pop();
    if buf.last() == Some(&b'\r') {
        buf.pop();
    }
    Ok(String::from_utf8_lossy(&buf).into_owned())
}

/// The status line and headers, names lowercased.
fn head(r: &mut impl BufRead) -> Result<(u16, Headers), Fail> {
    let first = line(r)?;
    let mut parts = first.split(' ');
    let status = match (parts.next(), parts.next()) {
        (Some(v), Some(code)) if v.starts_with("HTTP/1.") => code.parse::<u16>().ok(),
        _ => None,
    }
    .ok_or_else(|| Fail::Said(format!("the server answered {}, not HTTP", quote(&first))))?;
    let mut headers = Vec::new();
    let mut size = 0;
    loop {
        let l = line(r)?;
        if l.is_empty() {
            return Ok((status, headers));
        }
        size += l.len();
        if size > HEADERS {
            return Err(Fail::Said("the answer exceeds what lfm check reads".into()));
        }
        if let Some((k, v)) = l.split_once(':') {
            headers.push((k.trim().to_ascii_lowercase(), v.trim().to_string()));
        }
    }
}

fn body(r: &mut impl BufRead, headers: &Headers, per_file: usize) -> Result<Vec<u8>, Fail> {
    let header = |k: &str| headers.iter().find(|(n, _)| n == k).map(|(_, v)| v.as_str());
    let too_big = || Fail::Said(format!("it is larger than the {} MiB lfm check reads per file", per_file >> 20));
    if header("transfer-encoding").is_some_and(|te| te.to_ascii_lowercase().contains("chunked")) {
        let mut b = Vec::new();
        loop {
            let l = line(r)?;
            let size = l.split(';').next().unwrap_or("").trim();
            // Hex digits only, and few enough that the size fits.
            let n = (!size.is_empty() && size.len() <= 15 && size.bytes().all(|c| c.is_ascii_hexdigit()))
                .then(|| usize::from_str_radix(size, 16).ok())
                .flatten()
                .ok_or_else(|| Fail::Said(format!("the server sent a malformed chunk size {}", quote(&l))))?;
            if n == 0 {
                while !line(r)?.is_empty() {}
                return Ok(b);
            }
            if b.len() + n > per_file {
                return Err(too_big());
            }
            let at = b.len();
            b.resize(at + n, 0);
            r.read_exact(&mut b[at..])?;
            line(r)?;
        }
    }
    match header("content-length") {
        Some(l) if !l.is_empty() && l.bytes().all(|c| c.is_ascii_digit()) => {
            // Digits only; more of them than fit is more than any file lfm takes.
            let n = l.parse::<usize>().ok().filter(|&n| n <= per_file).ok_or_else(too_big)?;
            let mut b = vec![0; n];
            r.read_exact(&mut b)?;
            Ok(b)
        }
        Some(l) => Err(Fail::Said(format!("the server sent a malformed Content-Length {}", quote(l)))),
        None => {
            // To the end of the connection. A TLS peer that closes without its close_notify ends the
            // body too: the request said Connection: close, and most servers close that way.
            let mut b = Vec::new();
            let mut chunk = [0u8; 1 << 16];
            loop {
                match r.read(&mut chunk) {
                    Ok(0) => return Ok(b),
                    Ok(k) => {
                        if b.len() + k > per_file {
                            return Err(too_big());
                        }
                        b.extend_from_slice(&chunk[..k]);
                    }
                    Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(b),
                    Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
                    Err(e) => return Err(e.into()),
                }
            }
        }
    }
}

/// Text in quotes, control characters escaped, as lfm's messages quote.
fn quote(s: &str) -> String {
    let mut q = String::with_capacity(s.len() + 2);
    q.push('"');
    for c in s.chars() {
        match c {
            '"' => q.push_str("\\\""),
            '\\' => q.push_str("\\\\"),
            '\n' => q.push_str("\\n"),
            '\t' => q.push_str("\\t"),
            c if (c as u32) < 0x20 || c == '\x7f' => q.push_str(&format!("\\x{:02x}", c as u32)),
            c => q.push(c),
        }
    }
    q.push('"');
    q
}

// ── Proxies from the environment ──

fn env(k: &str) -> Option<String> {
    [k.to_string(), k.to_ascii_lowercase()].iter().find_map(|k| std::env::var(k).ok().map(|v| v.trim().to_string()).filter(|v| !v.is_empty()))
}

fn no_proxy(host: &str, list: &str) -> bool {
    list.split(',').any(|e| {
        let e = e.trim().to_ascii_lowercase();
        e == "*" || (!e.is_empty() && (host == e || host.ends_with(&if e.starts_with('.') { e.clone() } else { format!(".{e}") })))
    })
}

/// The proxy a URL goes through, from the environment `env` reads.
fn proxy(u: &Url, env: &dyn Fn(&str) -> Option<String>) -> Option<Url> {
    let host = bare_host(u);
    if env("NO_PROXY").is_some_and(|l| no_proxy(&host, &l)) {
        return None;
    }
    let p = env(if u.scheme() == "https" { "HTTPS_PROXY" } else { "HTTP_PROXY" })?;
    Url::parse(&if p.contains("://") { p } else { format!("http://{p}") }).ok().filter(|p| p.host().is_some())
}

#[cfg(test)]
mod tests;
