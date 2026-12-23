(define-module (interleaved packages claude-code)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix build-system gnu)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages networking)
  #:use-module (gnu packages rust-apps)
  #:use-module (gnu packages virtualization))

;; Claude Code is Anthropic's command line coding tool.  It ships only as a
;; closed-source prebuilt native binary, so this packages fetches that binary and
;; wraps it to run on Guix.  The binary is proprietary, so the package is nonfree
;; and stays out of the published build set.  See docs/adr/0015 and docs/adr/0013,
;; and the nixpkgs claude-code package this wrapper follows.
;;
;; The binary is a self-contained bundle with data appended after the ELF.  A
;; patchelf rpath rewrite corrupts it under patchelf 0.18, though setting the
;; interpreter alone is safe.  So the package patches nothing, and the wrapper runs
;; the binary through Guix's loader, which keeps Anthropic's binary byte-identical.

;; Claude Code is proprietary.  (guix licenses) ships only free licenses, so name
;; Anthropic's commercial terms with the raw license constructor.
(define %anthropic-license
  (license:license "Anthropic Commercial Terms of Service"
                   "https://www.anthropic.com/legal/commercial-terms"
                   "Proprietary.  A user accepts Anthropic's commercial terms."))

;; Package source files, in a subdirectory beside this module, found on the module
;; load path so they resolve under both -L modules and guix pull.  See docs/adr/0019.
(define (package-file name)
  (local-file (search-path %load-path
                           (string-append "interleaved/packages/claude-code/"
                                          name))))

(define %claude-wrapper (package-file "claude-wrapper.sh"))

(define-public claude-code
  (package
    (name "claude-code")
    ;; Keep the version an inline literal.  guix refresh -u rewrites it in place,
    ;; and update-package-source only edits inside the package form, so a define
    ;; variable outside this form would be unreachable.  See docs/adr/0016.
    (version "2.1.357")
    (source
     (origin
       (method url-fetch)
       ;; The release host serves a zstd-compressed binary per platform.  The
       ;; claude-code guix updater bumps this version, and guix refresh refetches
       ;; the hash.  See modules/guix/import/claude-code.scm and refresh ticket 06.
       (uri (string-append "https://downloads.claude.ai/claude-code-releases/"
                           version "/linux-x64/claude.zst"))
       (file-name (string-append "claude-code-" version ".zst"))
       (sha256
        (base32 "1pyj6a010jwdp42ilh57aq3bxvsslcb09yvxx2r4b34rjws626y8"))))
    (build-system gnu-build-system)
    (supported-systems '("x86_64-linux"))
    (inputs
     `(("glibc" ,glibc)
       ("bash-minimal" ,bash-minimal)
       ("alsa-lib" ,alsa-lib)
       ("ripgrep" ,ripgrep)
       ("procps" ,procps)
       ("bubblewrap" ,bubblewrap)
       ("socat" ,socat)))
    (native-inputs
     `(("zstd" ,zstd)))
    (arguments
     (list
      #:tests? #f
      ;; The binary is a self-contained bundle, so a strip corrupts it.
      #:strip-binaries? #f
      ;; The wrapper runs the binary through the loader, so the binary keeps its
      ;; own interpreter and carries no runpath for the validator to check.
      #:validate-runpath? #f
      #:phases
      #~(modify-phases %standard-phases
          (delete 'configure)
          (delete 'build)
          ;; The source is a single compressed binary, not an archive, so the
          ;; stock unpack cannot handle it.  Decompress it into the build tree.
          (replace 'unpack
            (lambda* (#:key source #:allow-other-keys)
              (invoke "unzstd" "-o" "claude" source)
              (chmod "claude" #o755)))
          (replace 'install
            (lambda* (#:key inputs outputs #:allow-other-keys)
              (let* ((out (assoc-ref outputs "out"))
                     (libexec (string-append out "/libexec/claude-code"))
                     (bin (string-append out "/bin"))
                     (real (string-append libexec "/claude"))
                     (bash (search-input-file inputs "/bin/bash"))
                     (glibc (assoc-ref inputs "glibc"))
                     ;; Guix's loader runs the foreign binary with no edit to it.
                     ;; Its NEEDED set is the glibc family alone, so glibc on the
                     ;; loader's library path resolves every one.
                     (loader (string-append glibc "/lib/ld-linux-x86-64.so.2"))
                     ;; Guix ripgrep and the sandbox helpers the tool calls at
                     ;; runtime, so the wrapper puts them on PATH.
                     (path (string-join
                            (list (string-append (assoc-ref inputs "ripgrep") "/bin")
                                  (string-append (assoc-ref inputs "procps") "/bin")
                                  (string-append (assoc-ref inputs "bubblewrap") "/bin")
                                  (string-append (assoc-ref inputs "socat") "/bin"))
                            ":"))
                     ;; The binary opens libasound at runtime, so the wrapper adds
                     ;; it to LD_LIBRARY_PATH.
                     (ldpath (string-append (assoc-ref inputs "alsa-lib") "/lib"))
                     (claude (string-append bin "/claude")))
                (install-file "claude" libexec)
                (chmod real #o555)
                (mkdir-p bin)
                ;; Install the claude wrapper from its own shell file, then patch
                ;; the store paths into it.  The wrapper logic and its notes live in
                ;; claude-wrapper.sh, not here.  See docs/adr/0019.
                (copy-file #$%claude-wrapper claude)
                (make-file-writable claude)
                (substitute* claude
                  (("@BASH@") bash)
                  (("@PATH@") path)
                  (("@LDPATH@") ldpath)
                  (("@LOADER@") loader)
                  (("@GLIBC@") glibc)
                  (("@REAL@") real))
                (chmod claude #o555)))))))
    (synopsis "Agentic command line tool for software engineering with Claude")
    (description
     "Claude Code is Anthropic's command line tool for agentic coding.  It reads
and edits files, runs commands, and drives a project from the terminal.  This
package installs Anthropic's prebuilt binary and wraps it to run on Guix System
through Guix's loader, with Guix ripgrep and the Guix sandbox tools.  The
@command{claude} command starts it.  The binary is proprietary, under Anthropic's
commercial terms.")
    (home-page "https://github.com/anthropics/claude-code")
    (license %anthropic-license)))
