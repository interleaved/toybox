(define-module (interleaved packages vlutils)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix utils)
  #:use-module (guix build-system gnu)
  #:use-module ((guix licenses) #:prefix license:))

;; vlutils is the VictoriaLogs tool bundle.  It provides vlogscli, the LogsQL
;; query client, and vlagent, the log forwarder.  Upstream ships a prebuilt static
;; binary archive per architecture, which runs on Guix with no patching, so this
;; packages fetches that archive and installs each binary bare, the adguard-home
;; idiom.  No patchelf and no wrapper.  See .scratch/logging/issues/02e.

(define %version "1.56.0")

;; Each supported system maps to its release asset arch and its sha256.  Carry
;; both in a system-keyed alist, selected by a helper, the adguard-home idiom.
;; guix refresh rewrites a hash wherever it sits, so the alist stays refresh-ready.
(define %releases
  '(("x86_64-linux"  "amd64" "0jnqjv1yya20rz315igb4xml6hi34lzvx6i88l16r0cmgr072sjn")
    ("aarch64-linux" "arm64" "0f6sm77bzq4lh81zmfnp7v414y7nm7za0nq7m57snwsih8xc8g92")))

;; Return the (system arch hash) row for SYSTEM, or the first row as a well-formed
;; default on an unsupported system.  supported-systems gates the real build, so
;; the default only keeps the module loadable on any system.
(define (release-for system)
  (or (assoc system %releases)
      (car %releases)))

(define (asset-suffix system)
  (cadr (release-for system)))

(define (asset-hash system)
  (caddr (release-for system)))

(define-public vlutils
  (package
    (name "vlutils")
    (version %version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/VictoriaMetrics/VictoriaLogs/releases/download/v"
             version "/vlutils-linux-"
             (asset-suffix (%current-system)) "-v" version ".tar.gz"))
       (file-name (string-append "vlutils-" version "-"
                                 (asset-suffix (%current-system)) ".tar.gz"))
       (sha256
        (base32 (asset-hash (%current-system))))))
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
