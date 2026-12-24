(define-module (interleaved packages mango)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix utils)
  #:use-module (guix build-system gnu)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages java))

;; Mango is a self-hosted manga reader that runs Mihon extensions.  Upstream ships
;; a prebuilt server binary per architecture.  Unlike the adguard-home static Go
;; binaries, mango is a dynamic glibc Rust binary, so it needs the Guix loader.  It
;; takes the datalevin idiom: no patchelf, and a wrapper that runs the binary
;; through the glibc loader with an explicit library path.  The archive also ships
;; the extension host as jars, which a JVM runs, so the package carries openjdk and
;; points MANGO_JAVA and MANGO_HOST_DIR into the store.  See .scratch/mango/issues/02.

(define %version "1.8.2")

;; Each supported system maps to its release asset arch and its sha256.  The asset
;; name carries the arch as the Guix system arch itself, so the suffix is x86_64 or
;; aarch64.  guix refresh rewrites a hash wherever it sits, so the alist stays
;; refresh-ready.  The origin reads (%current-system), the build host's system, so
;; each arch is built natively, not cross-emulated.
(define %releases
  '(("x86_64-linux"  "x86_64"  "0sxlkl72rjfyd53slg6z6xqhxlvvckv7h023clkdzg2z95s8ahv9")
    ("aarch64-linux" "aarch64" "19hpn6n6961qwls96ipp0xbsc62zmj8xayh8fk5x9cv2rsfg28cf")))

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

;; The dynamic binary names its ELF interpreter per arch.  The wrapper runs the
;; binary through this loader, so it resolves against the Guix glibc, not an FHS path.
(define (loader-name system)
  (if (string-prefix? "aarch64" system)
      "ld-linux-aarch64.so.1"
      "ld-linux-x86-64.so.2"))

;; Package source files, in a subdirectory beside this module, found on the module
;; load path so they resolve under both -L modules and guix pull.  See docs/adr/0019.
(define (package-file name)
  (local-file (search-path %load-path
                           (string-append "interleaved/packages/mango/" name))))

(define %mango-wrapper (package-file "mango-wrapper.sh"))

(define-public mango
  (package
    (name "mango")
    (version %version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/apixelsnet/mango/releases/download/v"
             version "/mango-" version "-linux-"
             (asset-suffix (%current-system)) ".tar.gz"))
       (file-name (string-append "mango-" version "-"
                                 (asset-suffix (%current-system)) ".tar.gz"))
       (sha256
        (base32 (asset-hash (%current-system))))))
    (build-system gnu-build-system)
    (supported-systems '("x86_64-linux" "aarch64-linux"))
    (arguments
     (list
      #:tests? #f
      ;; The binary ships stripped from upstream, and the wrapper provides the
      ;; library path, so there is no runpath for the validator to check.
      #:strip-binaries? #f
      #:validate-runpath? #f
      #:phases
      #~(modify-phases %standard-phases
          ;; The archive holds one top-level directory, so strip it and extract
          ;; the binary, the host jars, and the license files into place.
          (replace 'unpack
            (lambda* (#:key source #:allow-other-keys)
              (invoke "tar" "xf" source "--strip-components=1")))
          (delete 'configure)
          (delete 'build)
          ;; The payload is a binary and jars, so do not scan it for shebangs.
          (delete 'patch-source-shebangs)
          (delete 'patch-generated-file-shebangs)
          (delete 'patch-usr-bin-file)
          ;; Install the real binary and the host jars under libexec, then write a
          ;; wrapper that runs the binary through the glibc loader.  The wrapper
          ;; exports only the store-pointing variables, MANGO_JAVA for the Java
          ;; host and MANGO_HOST_DIR for the jars.  It leaves MANGO_DATA,
          ;; MANGO_LISTEN, and MANGO_WEBVIEW at upstream defaults, for the service.
          (replace 'install
            (lambda* (#:key inputs outputs #:allow-other-keys)
              (let* ((out     (assoc-ref outputs "out"))
                     (bin     (string-append out "/bin"))
                     (libexec (string-append out "/libexec/mango"))
                     (hostdir (string-append libexec "/host"))
                     (binary  (string-append libexec "/mango"))
                     (glibc   (assoc-ref inputs "glibc"))
                     (gcc:lib (assoc-ref inputs "gcc"))
                     (jdk     (assoc-ref inputs "openjdk"))
                     (bash    (assoc-ref inputs "bash-minimal"))
                     (libpath (string-append glibc "/lib:" gcc:lib "/lib"))
                     (wrapper (string-append bin "/mango")))
                (mkdir-p libexec)
                (mkdir-p hostdir)
                (copy-file "mango" binary)
                (chmod binary #o555)
                (for-each (lambda (jar)
                            (install-file (string-append "host/" jar) hostdir))
                          '("runtime.jar" "bcprov.jar" "mango-host.jar"))
                (mkdir-p bin)
                ;; Install the mango wrapper from its own shell file, then patch
                ;; the store paths into it.  The wrapper logic and its notes live
                ;; in mango-wrapper.sh, not here.  See docs/adr/0019.
                (copy-file #$%mango-wrapper wrapper)
                (make-file-writable wrapper)
                (substitute* wrapper
                  (("@BASH@") bash)
                  (("@JDK@") jdk)
                  (("@HOSTDIR@") hostdir)
                  (("@GLIBC@") glibc)
                  (("@LOADER@") #$(loader-name (%current-system)))
                  (("@LIBPATH@") libpath)
                  (("@BINARY@") binary))
                (chmod wrapper #o555)))))))
    (inputs
     (list glibc `(,gcc "lib") openjdk21 bash-minimal))
    (synopsis "Self-hosted manga reader that runs Mihon extensions")
    (description
     "Mango is a self-hosted manga and manhwa reader.  It serves a web UI, reads
from Mihon-compatible extensions and local files, and tracks reading progress.
This package installs the upstream prebuilt server binary, run through the Guix
loader, with the extension host jars and an OpenJDK runtime.  The @command{mango}
command starts the server.")
    (home-page "https://github.com/apixelsnet/mango")
    (license license:asl2.0)))
