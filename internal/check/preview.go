package check

import (
	"fmt"
	"net"
	"net/url"
	"strings"

	"github.com/Anonyfox/lfm/internal/urlcheck"
)

// LoopbackPreview reports whether the inspected page was served on loopback.
func (d *Document) LoopbackPreview() bool { return loopbackURL(d.Options.ServedURL) }

func loopbackURL(raw string) bool {
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") {
		return false
	}
	host := u.Hostname()
	return strings.EqualFold(host, "localhost") || net.ParseIP(host).IsLoopback()
}

// PreviewOrigin maps references for rule evaluation while the reader keeps the served URLs.
type PreviewOrigin struct{ served, judged *url.URL }

func NewPreviewOrigin(target, origin string) (*PreviewOrigin, error) {
	if !loopbackURL(target) {
		return nil, fmt.Errorf("--origin requires a loopback HTTP(S) target; pass the local server URL or omit --origin")
	}
	served, _ := url.Parse(target)
	u, err := url.Parse(origin)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Hostname() == "" || u.User != nil || (u.EscapedPath() != "" && u.EscapedPath() != "/") || strings.ContainsAny(origin, "?#") || strings.HasSuffix(u.Host, ":") {
		return nil, fmt.Errorf("use an HTTP(S) origin such as --origin https://example.org without credentials, path, query or fragment")
	}
	if parsed, err := urlcheck.New("").Resolve(origin); err != nil || len(parsed.ValidationErrors()) != 0 {
		return nil, fmt.Errorf("use a valid host and optional port in --origin, such as https://example.org")
	}
	served = &url.URL{Scheme: served.Scheme, Host: served.Host}
	u.Path = ""
	return &PreviewOrigin{served, u}, nil
}

func (p *PreviewOrigin) Origin() string { return p.judged.String() }
func (p *PreviewOrigin) Note() string {
	return fmt.Sprintf("Loopback URLs on %s judged as %s.", p.served, p.judged)
}

func (p *PreviewOrigin) Map(raw string) string {
	if p == nil {
		return raw
	}
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" {
		return raw
	}
	if u.Scheme == "" {
		u.Scheme = p.served.Scheme
	}
	if u.Scheme != p.served.Scheme || !strings.EqualFold(u.Hostname(), p.served.Hostname()) || effectivePort(u) != effectivePort(p.served) {
		return raw
	}
	// Keep the authored suffix, including empty delimiters and escape spelling.
	_, authority, _ := strings.Cut(raw, "//")
	end := strings.IndexAny(authority, "/?#")
	suffix := ""
	if end >= 0 {
		suffix = authority[end:]
		authority = authority[:end]
	}
	credentials := ""
	if at := strings.LastIndexByte(authority, '@'); at >= 0 {
		credentials = authority[:at+1]
	}
	return p.judged.Scheme + "://" + credentials + p.judged.Host + suffix
}

func effectivePort(u *url.URL) string {
	if port := u.Port(); port != "" {
		return port
	}
	if u.Scheme == "https" {
		return "443"
	}
	return "80"
}

// previewURL maps only the served origin onto the declared public canonical.
// The boolean marks a loopback URL whose public-host requirements cannot be judged.
func (d *Document) previewURL(raw string) (string, bool) {
	if d.Options.PreviewOrigin != nil {
		return d.Options.PreviewOrigin.Map(raw), false
	}
	if !d.LoopbackPreview() || !loopbackURL(raw) {
		return raw, false
	}
	u, _ := url.Parse(raw)
	served, _ := url.Parse(d.Options.ServedURL)
	live, err := url.Parse(d.Options.URL)
	if err == nil && publicURL(d.Options.URL) && strings.EqualFold(u.Scheme, served.Scheme) && strings.EqualFold(u.Host, served.Host) {
		u.Scheme, u.Host = live.Scheme, live.Host
		return u.String(), false
	}
	return raw, true
}

// publicPreviewURL defers only the preview origin, retaining URL-shape checks.
func publicPreviewURL(raw string, local bool) bool {
	if !local {
		return publicURL(raw)
	}
	u, err := url.Parse(raw)
	if err != nil {
		return false
	}
	u.Host, u.Scheme = "example.org", "https"
	return publicURL(u.String())
}
