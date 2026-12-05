package compile

import (
	"testing"

	"github.com/Anonyfox/lfm/internal/diagnostic"
)

func TestAuditWarningsInReportTotal(t *testing.T) {
	r := Result{Validation: summarize("html", []diagnostic.Diagnostic{{Rule: "seo.social", Severity: diagnostic.Warning}})}
	audit := []diagnostic.Diagnostic{{Rule: "lighthouse.performance", Severity: diagnostic.Warning}}
	if !r.revalidate("audit", audit, nil) || r.Warnings() != 2 {
		t.Fatalf("audit report: %+v", r.Validation)
	}
}
