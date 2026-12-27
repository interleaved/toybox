(define-module (interleaved packages victoria-metrics)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix utils)
  #:use-module (guix build-system gnu)
  #:use-module ((guix licenses) #:prefix license:))

;; The VictoriaMetrics family: victoria-logs, the vmutils tool bundle, and the
;; vlutils tool bundle.  Each ships a prebuilt static binary archive per
;; architecture, which runs on Guix with no patching, so this module fetches each
;; archive and installs its binaries bare, the adguard-home idiom.  No patchelf and
;; no wrapper.  The three share this file because they release together, yet each
;; refreshes on its own: the refresh sidecar carries one scoped unit per package,
;; keyed by the %<package>-version and %<package>-releases defines below.  See
;; docs/adr/0021 and .scratch/logging/issues/02a, 02b, 02e.

;; Each package keeps its own version and its own system-keyed release alist.  A
;; row is (system arch sha256).  The refresh rewrites a package's version and its
;; own alist in place, so the defines carry the package prefix.

;; Return the (system arch hash) row for SYSTEM in RELEASES, or the first row as a
;; well-formed default on an unsupported system.  supported-systems gates the real
;; build, so the default only keeps the module loadable on any system.  The origin
;; reads (%current-system), the build host's system, so each arch is built
;; natively, not cross-emulated.
(define (release-for releases system)
  (or (assoc system releases)
      (car releases)))

(define (asset-suffix releases system)
  (cadr (release-for releases system)))

(define (asset-hash releases system)
  (caddr (release-for releases system)))

;; ---- victoria-logs ----

(define %victoria-logs-version "1.57.0")
(define %victoria-logs-releases
  '(("x86_64-linux"  "amd64" "0g17qjdbsxshvgsq1vgfwjdhd4j169f63nw0mdq9bqjwnsgb1xpl")
    ("aarch64-linux" "arm64" "16zv09xgy12lz264g00j1vawjb447c8qnm27x5ihbi7r2c51yvc9")))

(define-public victoria-logs
  (package
    (name "victoria-logs")
    (version %victoria-logs-version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/VictoriaMetrics/VictoriaLogs/releases/download/v"
             version "/victoria-logs-linux-"
             (asset-suffix %victoria-logs-releases (%current-system))
             "-v" version ".tar.gz"))
       (file-name (string-append "victoria-logs-" version "-"
                                 (asset-suffix %victoria-logs-releases
                                               (%current-system))
                                 ".tar.gz"))
       (sha256
        (base32 (asset-hash %victoria-logs-releases (%current-system))))))
    (build-system gnu-build-system)
    (supported-systems '("x86_64-linux" "aarch64-linux"))
    (arguments
     (list
      #:tests? #f
      ;; The binary is a stripped static Go executable, so leave it as upstream
      ;; shipped it: no strip, and no runpath for the validator to check.
      #:strip-binaries? #f
      #:validate-runpath? #f
      #:phases
      #~(modify-phases %standard-phases
          ;; The archive holds the one binary with no top-level directory, so the
          ;; default unpack's chdir has nothing to enter.  Extract in place.
          (replace 'unpack
            (lambda* (#:key source #:allow-other-keys)
              (invoke "tar" "xf" source)))
          (delete 'configure)
          (delete 'build)
          ;; Install the static binary under its canonical command name.
          (replace 'install
            (lambda* (#:key outputs #:allow-other-keys)
              (let* ((out (assoc-ref outputs "out"))
                     (bin (string-append out "/bin"))
                     (dst (string-append bin "/victoria-logs")))
                (mkdir-p bin)
                (copy-file "victoria-logs-prod" dst)
                (chmod dst #o555)))))))
    (synopsis "Log database with an embedded query UI")
    (description
     "VictoriaLogs is a log database that ingests, stores, and queries logs with
LogsQL.  It serves an embedded web UI at @code{/select/vmui/}.  This package
installs the upstream prebuilt static binary as @command{victoria-logs}, which runs
on Guix System with no patching.  The @command{victoria-logs} command starts it.")
    (home-page "https://github.com/VictoriaMetrics/VictoriaLogs")
    (license license:asl2.0)))

;; ---- vmutils ----

(define %vmutils-version "1.159.0")
(define %vmutils-releases
  '(("x86_64-linux"  "amd64" "0nvir19c0kn1qrdl1irdkvv91mjivk492hjfd9i9ysrkp22n5971")
    ("aarch64-linux" "arm64" "05kbyb6j3fa6qslx0sljfi1mjxzvnb7j3yn3sphwixaqb26i0k1i")))

(define-public vmutils
  (package
    (name "vmutils")
    (version %vmutils-version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/VictoriaMetrics/VictoriaMetrics/releases/download/v"
             version "/vmutils-linux-"
             (asset-suffix %vmutils-releases (%current-system))
             "-v" version ".tar.gz"))
       (file-name (string-append "vmutils-" version "-"
                                 (asset-suffix %vmutils-releases (%current-system))
                                 ".tar.gz"))
       (sha256
        (base32 (asset-hash %vmutils-releases (%current-system))))))
    (build-system gnu-build-system)
    (supported-systems '("x86_64-linux" "aarch64-linux"))
    (arguments
     (list
      #:tests? #f
      ;; The binaries are stripped static Go executables, so leave them as
      ;; upstream shipped them: no strip, and no runpath for the validator.
      #:strip-binaries? #f
      #:validate-runpath? #f
      #:phases
      #~(modify-phases %standard-phases
          ;; The archive is a flat set of files with no top-level directory, so
          ;; the default unpack's chdir has nothing to enter.  Extract in place.
          (replace 'unpack
            (lambda* (#:key source #:allow-other-keys)
              (invoke "tar" "xf" source)))
          (delete 'configure)
          (delete 'build)
          ;; Install each -prod binary under its canonical command name.
          (replace 'install
            (lambda* (#:key outputs #:allow-other-keys)
              (let* ((out (assoc-ref outputs "out"))
                     (bin (string-append out "/bin")))
                (mkdir-p bin)
                (for-each
                 (lambda (cmd)
                   (let ((dst (string-append bin "/" cmd)))
                     (copy-file (string-append cmd "-prod") dst)
                     (chmod dst #o555)))
                 '("vmagent" "vmalert" "vmalert-tool" "vmauth"
                   "vmbackup" "vmrestore" "vmctl"))))))))
    (synopsis "VictoriaMetrics command-line tools, including the vmauth gate")
    (description
     "vmutils is the VictoriaMetrics tool bundle.  It provides @command{vmauth}, an
authenticating reverse proxy that gates a VictoriaLogs or VictoriaMetrics
instance, together with @command{vmagent}, @command{vmalert},
@command{vmalert-tool}, @command{vmbackup}, @command{vmrestore}, and
@command{vmctl}.  This package installs the upstream prebuilt static binaries,
which run on Guix System with no patching.")
    (home-page "https://github.com/VictoriaMetrics/VictoriaMetrics")
    (license license:asl2.0)))

;; ---- vlutils ----

(define %vlutils-version "1.57.0")
(define %vlutils-releases
  '(("x86_64-linux"  "amd64" "1ycs3m94m0hlirdrbf0p4jr50w5mp45667wzcf2qgqr5i44d7xv7")
    ("aarch64-linux" "arm64" "0zbj7z007gd7ypny3my4ampn21shngqks10npmwq4vg5jqgqfwyz")))

(define-public vlutils
  (package
    (name "vlutils")
    (version %vlutils-version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/VictoriaMetrics/VictoriaLogs/releases/download/v"
             version "/vlutils-linux-"
             (asset-suffix %vlutils-releases (%current-system))
             "-v" version ".tar.gz"))
       (file-name (string-append "vlutils-" version "-"
                                 (asset-suffix %vlutils-releases (%current-system))
                                 ".tar.gz"))
       (sha256
        (base32 (asset-hash %vlutils-releases (%current-system))))))
    (build-system gnu-build-system)
    (supported-systems '("x86_64-linux" "aarch64-linux"))
    (arguments
     (list
      #:tests? #f
      ;; The binaries are stripped static Go executables, so leave them as
      ;; upstream shipped them: no strip, and no runpath for the validator.
      #:strip-binaries? #f
      #:validate-runpath? #f
      #:phases
      #~(modify-phases %standard-phases
          ;; The archive is a flat set of files with no top-level directory, so
          ;; the default unpack's chdir has nothing to enter.  Extract in place.
          (replace 'unpack
            (lambda* (#:key source #:allow-other-keys)
              (invoke "tar" "xf" source)))
          (delete 'configure)
          (delete 'build)
          ;; Install each -prod binary under its canonical command name.
          (replace 'install
            (lambda* (#:key outputs #:allow-other-keys)
              (let* ((out (assoc-ref outputs "out"))
                     (bin (string-append out "/bin")))
                (mkdir-p bin)
                (for-each
                 (lambda (cmd)
                   (let ((dst (string-append bin "/" cmd)))
                     (copy-file (string-append cmd "-prod") dst)
                     (chmod dst #o555)))
                 '("vlagent" "vlogscli"))))))))
    (synopsis "VictoriaLogs command-line tools")
    (description
     "vlutils is the VictoriaLogs tool bundle.  It provides @command{vlogscli}, an
interactive LogsQL query client, and @command{vlagent}, a log collection and
forwarding agent.  This package installs the upstream prebuilt static binaries,
which run on Guix System with no patching.")
    (home-page "https://github.com/VictoriaMetrics/VictoriaLogs")
    (license license:asl2.0)))
