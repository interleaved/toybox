(define-module (interleaved packages adguard-home)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix utils)
  #:use-module (guix build-system gnu)
  #:use-module ((guix licenses) #:prefix license:))

;; AdGuard Home is a network-wide DNS ad and tracker blocker.  Upstream ships a
;; prebuilt static binary per architecture, which runs on Guix with no patching,
;; so this packages fetches that binary and installs it bare.  No patchelf and no
;; wrapper.  See adguard-home ticket 01, and the refresh follow-up for how the two
;; per-arch hashes update.

(define %version "1.0.2")

;; Each supported system maps to its release asset arch and its sha256.  Carry
;; both in a system-keyed alist, selected by a helper, the bootstrap.scm idiom.
;; guix refresh rewrites a hash wherever it sits, so the alist stays refresh-ready.
;;
;; The origin reads (%current-system), the build host's system, so each arch is
;; built natively, as the openjdk bootstrap does in gnu/packages/java.scm.  A
;; --system build from another arch does not re-pick the source, so aarch64 is
;; built on an aarch64 host, not cross-emulated from x86_64.
(define %releases
  '(("x86_64-linux"  "amd64" "0b7c9wqk80gjkwzy13prfym629wwfxp3qbkm5bqqbgxxxq1j69v5")
    ("aarch64-linux" "arm64" "0d88x9iwfq2gp9gqnbbd62q6bw6jcb7vxc4q1faw4v7n1s58q7c1")))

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

(define-public adguard-home
  (package
    (name "adguard-home")
    (version %version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/AdguardTeam/AdGuardHome/releases/download/v"
             version "/AdGuardHome_linux_"
             (asset-suffix (%current-system)) ".tar.gz"))
       (file-name (string-append "adguard-home-" version "-"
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
          (delete 'configure)
          (delete 'build)
          ;; Install the static binary as adguard-home.  The license phase picks
          ;; up LICENSE.txt; the README, the changelog, and the .sig stay out.
          (replace 'install
            (lambda* (#:key outputs #:allow-other-keys)
              (let* ((out (assoc-ref outputs "out"))
                     (bin (string-append out "/bin")))
                (mkdir-p bin)
                (copy-file "AdGuardHome" (string-append bin "/adguard-home"))
                (chmod (string-append bin "/adguard-home") #o555)))))))
    (synopsis "Network-wide DNS server that blocks ads and trackers")
    (description
     "AdGuard Home is a network-wide DNS server that blocks ads and trackers.  It
filters DNS queries for every device on a network, and serves a web dashboard for
rules, clients, and query logs.  This package installs the upstream prebuilt
static binary, which runs on Guix System with no patching.  The
@command{adguard-home} command starts it.")
    (home-page "https://github.com/AdguardTeam/AdGuardHome")
    (license license:gpl3)))
