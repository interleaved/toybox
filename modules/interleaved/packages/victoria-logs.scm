(define-module (interleaved packages victoria-logs)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix utils)
  #:use-module (guix build-system gnu)
  #:use-module ((guix licenses) #:prefix license:))

;; VictoriaLogs is a log database with an embedded query UI.  Upstream ships a
;; prebuilt static binary per architecture, which runs on Guix with no patching,
;; so this packages fetches that binary and installs it bare as victoria-logs, the
;; adguard-home idiom.  No patchelf and no wrapper.  victoria-logs runs standalone,
;; and the shepherd service composes it with the vmauth gate.  See
;; .scratch/logging/issues/02b.

(define %version "1.56.0")

;; Each supported system maps to its release asset arch and its sha256.  Carry
;; both in a system-keyed alist, selected by a helper, the adguard-home idiom.
;; guix refresh rewrites a hash wherever it sits, so the alist stays refresh-ready.
;;
;; The origin reads (%current-system), the build host's system, so each arch is
;; built natively.  A --system build from another arch does not re-pick the
;; source, so aarch64 is built on an aarch64 host, not cross-emulated from x86_64.
(define %releases
  '(("x86_64-linux"  "amd64" "17x6g78j12a5qis3afbd5dhh6wmic5h3598r34nl184yl7bdavbb")
    ("aarch64-linux" "arm64" "0gpbr3vm180s2yqn15syxmapdpiq8kiskks9r2dif21li1dhqw8x")))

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

(define-public victoria-logs
  (package
    (name "victoria-logs")
    (version %version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/VictoriaMetrics/VictoriaLogs/releases/download/v"
             version "/victoria-logs-linux-"
             (asset-suffix (%current-system)) "-v" version ".tar.gz"))
       (file-name (string-append "victoria-logs-" version "-"
                                 (asset-suffix (%current-system)) ".tar.gz"))
       (sha256
        (base32 (asset-hash (%current-system))))))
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
