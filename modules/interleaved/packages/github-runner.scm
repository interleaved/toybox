(define-module (interleaved packages github-runner)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix build-system gnu)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages elf)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages icu4c)
  #:use-module (gnu packages kerberos)
  #:use-module (gnu packages libunwind)
  #:use-module (gnu packages node)
  #:use-module (gnu packages texinfo)
  #:use-module (gnu packages tls))

;; The GitHub Actions runner is a prebuilt .NET 8 release.  .NET cannot be
;; bootstrapped from source, so we package the prebuilt tarball and patch it to
;; run natively on Guix System, with no FHS container.  The patchelf phase points
;; the bundled ELF binaries at Guix's loader and a fixed library set.  The bundled
;; node is dropped and replaced by symlinks to Guix node.  Two wrappers build a
;; writable runner root as a symlink farm and run the upstream scripts there,
;; because the runner writes its state next to its binaries.  See docs/adr/0013
;; and ticket github-runner/01.

;; Package source files, in a subdirectory beside this module, found on the module
;; load path so they resolve under both -L modules and guix pull.
(define (package-file name)
  (local-file (search-path %load-path
                           (string-append "interleaved/packages/github-runner/"
                                          name))))

(define %wrapper-source (package-file "github-runner-wrapper.sh"))
(define %man-config (package-file "github-runner-config.1"))
(define %man-run (package-file "github-runner-run.1"))
(define %manual-source (package-file "github-runner.texi"))

(define-public github-runner
  (package
    (name "github-runner")
    (version "2.338.2")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/actions/runner/releases/download/v"
                           version "/actions-runner-linux-x64-" version ".tar.gz"))
       (file-name (string-append "actions-runner-linux-x64-" version ".tar.gz"))
       (sha256
        (base32 "0h3w2j886mfmyi2c55smdixyjams18pp6lh8929n3b3v602g5sxs"))))
    (build-system gnu-build-system)
    ;; The release asset is actions-runner-linux-x64-<version>.tar.gz, so name it
    ;; for the GitHub updater.  guix refresh then tracks the actions/runner repo.
    (properties '((upstream-name . "actions-runner-linux-x64")))
    (supported-systems '("x86_64-linux"))
    (inputs
     `(("glibc" ,glibc)
       ("gcc:lib" ,gcc "lib")
       ("zlib" ,zlib)
       ("openssl" ,openssl)
       ("icu4c" ,icu4c)
       ("mit-krb5" ,mit-krb5)
       ("libunwind" ,libunwind)
       ("node" ,node)
       ("bash-minimal" ,bash-minimal)))
    (native-inputs
     `(("patchelf" ,patchelf)
       ("texinfo" ,texinfo)))
    (arguments
     (list
      #:tests? #f
      #:strip-binaries? #f
      #:validate-runpath? #f
      #:modules '((guix build gnu-build-system)
                  (guix build utils)
                  (ice-9 binary-ports)
                  (rnrs bytevectors))
      #:phases
      #~(modify-phases %standard-phases
          (delete 'configure)
          (delete 'build)
          ;; The release tarball extracts flat, with no top-level directory, so
          ;; the stock unpack cannot change into it.  Extract into a known dir.
          (replace 'unpack
            (lambda* (#:key source #:allow-other-keys)
              (mkdir "runner")
              (chdir "runner")
              (invoke "tar" "xzf" source)))
          ;; Patch the bundled ELF binaries to load against Guix, then drop the
          ;; bundled node and point the node paths at Guix node.
          (add-after 'unpack 'patch-runtime
            (lambda* (#:key inputs #:allow-other-keys)
              (let* ((glibc (assoc-ref inputs "glibc"))
                     (interp (string-append glibc "/lib/ld-linux-x86-64.so.2"))
                     (rpath (string-join
                             (list "$ORIGIN"
                                   (string-append glibc "/lib")
                                   (string-append (assoc-ref inputs "gcc:lib") "/lib")
                                   (string-append (assoc-ref inputs "zlib") "/lib")
                                   (string-append (assoc-ref inputs "openssl") "/lib")
                                   (string-append (assoc-ref inputs "icu4c") "/lib")
                                   (string-append (assoc-ref inputs "mit-krb5") "/lib")
                                   (string-append (assoc-ref inputs "libunwind") "/lib"))
                             ":"))
                     (node (assoc-ref inputs "node")))
                (define (elf? f)
                  (and (eq? 'regular (stat:type (lstat f)))
                       (call-with-input-file f
                         (lambda (port)
                           (equal? (get-bytevector-n port 4)
                                   (u8-list->bytevector '(#x7f #x45 #x4c #x46)))))))
                (define (has-interpreter? f)
                  (zero? (status:exit-val
                          (system* "patchelf" "--print-interpreter" f))))
                ;; Set the RPATH on every ELF file, and set the loader only on the
                ;; ones that already carry an interpreter (the executables), so a
                ;; shared object never gains a spurious interpreter.
                (for-each
                 (lambda (f)
                   (when (elf? f)
                     (invoke "patchelf" "--set-rpath" rpath f)
                     (when (has-interpreter? f)
                       (invoke "patchelf" "--set-interpreter" interp f))))
                 (find-files "bin"))
                ;; Drop the bundled node, including the musl variants, and point
                ;; node20 and node24 at Guix node.  node20 actions run on node 24.
                (for-each (lambda (d)
                            (when (file-exists? d)
                              (delete-file-recursively d)))
                          '("externals/node20" "externals/node24"
                            "externals/node20_alpine" "externals/node24_alpine"))
                (symlink node "externals/node20")
                (symlink node "externals/node24"))))
          (replace 'install
            (lambda* (#:key inputs outputs #:allow-other-keys)
              (let* ((out (assoc-ref outputs "out"))
                     (layout (string-append out "/share/github-runner"))
                     (bindir (string-append out "/bin"))
                     (dispatch (string-append out "/libexec/github-runner"))
                     (bash (string-append (assoc-ref inputs "bash-minimal")
                                          "/bin/bash"))
                     (glibc (assoc-ref inputs "glibc"))
                     (icu (assoc-ref inputs "icu4c")))
                ;; Install the immutable runner layout, preserving the node
                ;; symlinks rather than copying node itself.
                (mkdir-p layout)
                (copy-recursively "." layout)
                ;; Install one dispatcher script and patch the store paths into
                ;; it.  Two names on PATH reach it, so the populate logic lives in
                ;; one place.  See github-runner-wrapper.sh.
                (mkdir-p (dirname dispatch))
                (copy-file #$%wrapper-source dispatch)
                (make-file-writable dispatch)
                (substitute* dispatch
                  (("@BASH@") bash)
                  (("@GLIBC@") glibc)
                  (("@ICU@") icu)
                  (("@LAYOUT@") layout))
                (chmod dispatch #o555)
                (mkdir-p bindir)
                (symlink dispatch (string-append bindir "/github-runner-config"))
                (symlink dispatch (string-append bindir "/github-runner-run"))
                ;; Documentation, reached by man and info.  The profile wires up
                ;; MANPATH and INFOPATH and registers the Info dir entry.
                (let ((man1 (string-append out "/share/man/man1"))
                      (info (string-append out "/share/info")))
                  ;; Copy to the exact file name, since the local-file store name
                  ;; carries a hash prefix that man would not find.
                  (mkdir-p man1)
                  (copy-file #$%man-config
                             (string-append man1 "/github-runner-config.1"))
                  (copy-file #$%man-run
                             (string-append man1 "/github-runner-run.1"))
                  (mkdir-p info)
                  (invoke "makeinfo" "--no-split" #$%manual-source
                          "-o" (string-append info "/github-runner.info")))))))))
    (synopsis "GitHub Actions self-hosted runner, patched for Guix System")
    (description
     "This package provides the GitHub Actions self-hosted runner from the
upstream prebuilt release, patched to run natively on Guix System without an FHS
container.  The bundled .NET binaries are pointed at Guix libraries, and the
bundled Node.js is replaced by a symlink to Guix node.  Two commands,
@command{github-runner-config} and @command{github-runner-run}, populate a
writable runner root under the XDG base directories and run the upstream scripts
there.  The config command disables runner self-update by default.  Set
@env{GITHUB_RUNNER_INSTANCE} to run several runners under one account.  See the
@command{github-runner-config} and @command{github-runner-run} man pages and the
@code{github-runner} Info manual for the commands, the environment variables, and
examples.")
    (home-page "https://github.com/actions/runner")
    (license license:expat)))
