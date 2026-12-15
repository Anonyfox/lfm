// Expose esbuild's existing filesystem seam to our one pinned build. Go's
// temporary vendor tree is private to this build. The module cache is read-only.
package main

import (
	"os"
	"path/filepath"
	"strings"
)

func main() {
	root := filepath.Join("vendor", "github.com/evanw/esbuild")

	patch := func(rel, old, replacement string) {
		src := filepath.Join(root, rel)
		b, err := os.ReadFile(src)
		if err != nil {
			panic(err)
		}
		s := string(b)
		if strings.Count(s, old) != 1 {
			panic("review the esbuild filesystem binding in " + rel)
		}

		if err := os.WriteFile(src, []byte(strings.Replace(s, old, replacement, 1)), 0600); err != nil {
			panic(err)
		}
	}
	const field = "type BuildOptions struct {"
	patch("pkg/api/api.go", field, `func (b *BuildOptions) LfmBind(read func(string) (string, bool)) { b.lfmRead = read }
`+field+`
 lfmRead func(string) (string, bool)
`)
	patch("pkg/api/api_impl.go", "realFS, err := fs.RealFS(fs.RealFSOptions{\n\t\tAbsWorkingDir: absWorkingDir,", "realFS, err := fs.LfmFS(buildOpts.lfmRead, fs.RealFSOptions{\n\t\tAbsWorkingDir: absWorkingDir,")
	// The scan builds a second resolver after option validation.
	patch("pkg/api/api_impl.go", "type rebuildArgs struct {", "type rebuildArgs struct {\n lfmRead func(string) (string, bool)")
	patch("pkg/api/api_impl.go", "args := rebuildArgs{", "args := rebuildArgs{\n lfmRead: buildOpts.lfmRead,")
	patch("pkg/api/api_impl.go", "realFS, err := fs.RealFS(fs.RealFSOptions{\n\t\tAbsWorkingDir: args.absWorkingDir,", "realFS, err := fs.LfmFS(args.lfmRead, fs.RealFSOptions{\n\t\tAbsWorkingDir: args.absWorkingDir,")
	impl, err := os.ReadFile("bindfs/fs.go.in")
	if err != nil {
		panic(err)
	}
	if err := os.WriteFile(filepath.Join(root, "internal/fs/lfm.go"), impl, 0600); err != nil {
		panic(err)
	}
}
