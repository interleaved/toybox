(define-module (interleaved packages vmutils)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix utils)
  #:use-module (guix build-system gnu)
  #:use-module ((guix licenses) #:prefix license:))

;; vmutils is the VictoriaMetrics command-line tool bundle.  It provides vmauth,
;; the gate in front of VictoriaLogs, together with vmagent, vmalert, vmbackup,
;; and the rest.  Upstream ships a prebuilt static binary archive per
;; architecture, which runs on Guix with no patching, so this packages fetches
;; that archive and installs each binary bare, the adguard-home idiom.  No
;; patchelf and no wrapper.  See .scratch/logging/issues/02a, and 02c for the
;; refresh.

(define %version "1.158.0")

;; Each supported system maps to its release asset arch and its sha256.  Carry
;; both in a system-keyed alist, selected by a helper, the adguard-home idiom.
;; guix refresh rewrites a hash wherever it sits, so the alist stays refresh-ready.
;;
;; The origin reads (%current-system), the build host's system, so each arch is
;; built natively.  A --system build from another arch does not re-pick the
;; source, so aarch64 is built on an aarch64 host, not cross-emulated from x86_64.
(define %releases
  '(("x86_64-linux"  "amd64" "0d2k1fajzndpcfx8a9w0i108d7qxbf7dapsvrq6zh7hv07qa59qx")
    ("aarch64-linux" "arm64" "0whbb4f4ihqp2d2qhfcsrizdhinlxxwfwygrmijdmrx12g69gwzp")))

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

(define-public vmutils
  (package
    (name "vmutils")
    (version %version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/VictoriaMetrics/VictoriaMetrics/releases/download/v"
             version "/vmutils-linux-"
             (asset-suffix (%current-system)) "-v" version ".tar.gz"))
       (file-name (string-append "vmutils-" version "-"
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
