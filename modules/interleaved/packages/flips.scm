(define-module (interleaved packages flips)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (guix git-download)
  #:use-module (guix gexp)
  #:use-module (guix build-system gnu)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages gtk)
  #:use-module (gnu packages pkg-config))

;; Flips (Floating IPS) creates and applies IPS and BPS patches, the format
;; romhacks ship.  This channel packages it in two variants from one source: a
;; command-line `flips' the romhack build tool drives, and a `flips-gtk' GUI.
;;
;; Upstream lives on a login-gated Disroot Forgejo instance, which an anonymous
;; client cannot fetch.  A public channel needs an anonymous origin, so the source
;; is a public GitLab mirror of that repo.  See docs/adr/0022.
;;
;; The Flips version is its git commit count, so the tag v202 means 202 commits.
;; The Makefile reads that count from git, which the git-fetch checkout drops, so
;; the build passes it as COMMIT_COUNT.

(define %flips-version "202")
(define %flips-commit "b26838dc797a3a7cd32d2505019e8876b4636f79")

(define %flips-source
  (origin
    (method git-fetch)
    (uri (git-reference
          (url "https://gitlab.com/crinklywrappr/flips-mirror.git")
          (commit %flips-commit)))
    (file-name (string-append "flips-" %flips-version "-checkout"))
    (sha256
     (base32 "18d1n7fzxgm5ghyxnd2bx3yw53rwb20sjdmq60kyic2v36lpx4jg"))))

;; Build a BPS patch from two small files, apply it, and compare the result.  This
;; proves the apply path with no copyrighted ROM.  The GTK binary runs the same
;; command line, so both variants share this phase.
(define %flips-self-test
  #~(lambda* (#:key tests? #:allow-other-keys)
      (when tests?
        (call-with-output-file "clean.bin"
          (lambda (p) (display "flips self-test clean input\n" p)))
        (call-with-output-file "hack.bin"
          (lambda (p) (display "flips self-test HACKED output\n" p)))
        (invoke "./flips" "--create" "--bps" "clean.bin" "hack.bin" "test.bps")
        (invoke "./flips" "--apply" "test.bps" "clean.bin" "out.bin")
        (invoke "cmp" "out.bin" "hack.bin"))))

(define-public flips
  (package
    (name "flips")
    (version %flips-version)
    (source %flips-source)
    (build-system gnu-build-system)
    (supported-systems '("x86_64-linux"))
    (arguments
     (list
      #:make-flags
      #~(list "TARGET=cli"
              (string-append "COMMIT_COUNT=" #$%flips-version)
              "CFLAGS=-O3")
      #:phases
      #~(modify-phases %standard-phases
          ;; configure is a decoy that only prints build instructions.
          (delete 'configure)
          (replace 'check #$%flips-self-test)
          (replace 'install
            (lambda _
              (install-file "flips" (string-append #$output "/bin")))))))
    (synopsis "Floating IPS, a BPS and IPS patch tool (command line)")
    (description
     "Floating IPS (Flips) creates and applies IPS and BPS patches, the format
romhacks ship.  This variant builds the command-line program.  The command
@command{flips --apply patch.bps rom out} applies a patch to a source ROM and
writes the output ROM, and it refuses a source checksum mismatch.  It installs the
binary as @command{flips}, so it does not co-exist in a profile with the
@code{flips-gtk} variant.")
    (home-page "https://gitlab.com/crinklywrappr/flips-mirror")
    (license license:gpl3+)))

(define-public flips-gtk
  (package
    (inherit flips)
    (name "flips-gtk")
    (arguments
     (substitute-keyword-arguments (package-arguments flips)
       ((#:make-flags _flags)
        #~(list "TARGET=gtk"
                (string-append "COMMIT_COUNT=" #$%flips-version)
                "CFLAGS=-O3"
                (string-append "PREFIX=" #$output)))
       ((#:phases phases)
        #~(modify-phases #$phases
            ;; The gtk target has its own install rule for the binary, the
            ;; desktop entry, and the icons.
            (replace 'install
              (lambda _
                (invoke "make" "install" "TARGET=gtk"
                        (string-append "PREFIX=" #$output))))))))
    (inputs (list gtk+))
    (native-inputs (list pkg-config))
    (synopsis "Floating IPS, a BPS and IPS patch tool (GTK GUI)")
    (description
     "Floating IPS (Flips) creates and applies IPS and BPS patches, the format
romhacks ship.  This variant builds the GTK graphical program, which also runs as
a full command-line program.  It installs the binary as @command{flips}, so it
does not co-exist in a profile with the command-line @code{flips} variant.")))
