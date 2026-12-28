(define-module (interleaved packages romhacks shared)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (guix build-system trivial)
  #:use-module (guix diagnostics)
  #:use-module (srfi srfi-1)
  #:export (make-romhack romhack-patch))

;; The romhack framework.  Romhacks ship curated BPS patches only.  No ROM enters
;; the store.  The romhack build tool applies a patch at runtime against the user's
;; own ROM.  make-romhack installs a hack's patches and one romhack.scm record under
;; share/romhacks/<name>/, so the build tool enumerates every hack from the active
;; profile.  The hack definitions live in romhacks.scm.  See docs/adr/0019 and
;; .scratch/romhacks/issues/03.

;; A patch spec: the record fields plus the origin that fetches the .bps.  type is
;; bps or recomp.  A recomp entry carries no file and no origin, which the format
;; reserves for the recomp track (.scratch/romhacks/issues/07).
(define* (romhack-patch #:key output base source-crc32 (type 'bps) file origin)
  `((output . ,output)
    (base . ,base)
    (source-crc32 . ,source-crc32)
    (type . ,type)
    (file . ,file)
    (origin . ,origin)))

;; The metadata record sexp: the name, the version, and one entry per patch.  The
;; origin stays out of the record, which only names the installed file.  A recomp
;; entry omits the file field.
(define (romhack-record name version patches)
  `((name ,name)
    (version ,version)
    (patches
     ,(map (lambda (e)
             `((output ,(assq-ref e 'output))
               (base ,(assq-ref e 'base))
               (source-crc32 ,(assq-ref e 'source-crc32))
               (type ,(assq-ref e 'type))
               ,@(let ((f (assq-ref e 'file)))
                   (if f `((file ,f)) '()))))
           (romhack-property-entries patches)))))

;; A romhack's description reads the same for every hack, so make-romhack shares it.
(define %romhack-description
  "This package installs a curated ROM patch set and a metadata record under
@file{share/romhacks}.  It ships the patch files only, never a ROM.  The romhack
build tool applies a patch at runtime against your own ROM, which you supply.")

;; The patch entries for the package's romhack property, the record fields with no
;; origin.  The romhack build tool reads this property to select the hacks a user
;; can apply, without a build.  See docs/adr/0023.
(define (romhack-property-entries patches)
  (map (lambda (p)
         `((output . ,(assq-ref p 'output))
           (base . ,(assq-ref p 'base))
           (source-crc32 . ,(assq-ref p 'source-crc32))
           (type . ,(assq-ref p 'type))
           (file . ,(assq-ref p 'file))))
       patches))

;; The constructor body, a plain function.  LOCATION is the source properties of the
;; hack's define-public, so the package's location is its own module file, not this
;; one.  The coverage gate maps a package to its sidecar by that location, so a hack
;; must point back at romhacks.scm.  The make-romhack macro below fills LOCATION in.
(define* (make-romhack* #:key name version patches synopsis home-page license
                        location)
  (package
    (name name)
    (version version)
    (source #f)
    (location (and=> location source-properties->location))
    (properties (list (cons 'romhack (romhack-property-entries patches))))
    (build-system trivial-build-system)
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils)
                       (ice-9 binary-ports)
                       (rnrs bytevectors))
          ;; The source CRC32 a BPS patch stores in its footer, the four bytes at
          ;; len-12, little-endian, as uppercase eight-digit hex.  This proves the
          ;; record's declared value against the patch itself, so a wrong value
          ;; fails the build.
          (define (bps-source-crc32 path)
            (call-with-input-file path
              (lambda (port)
                (seek port -12 SEEK_END)
                (let ((bv (get-bytevector-n port 4)))
                  (define (hx i)
                    (string-pad (number->string (bytevector-u8-ref bv i) 16)
                                2 #\0))
                  (string-upcase
                   (string-append (hx 3) (hx 2) (hx 1) (hx 0)))))
              #:binary #t))
          (let ((dir (string-append #$output "/share/romhacks/" #$name)))
            (mkdir-p dir)
            #$@(filter-map
                (lambda (p)
                  (let ((origin (assq-ref p 'origin))
                        (file (assq-ref p 'file))
                        (crc (assq-ref p 'source-crc32))
                        (type (assq-ref p 'type)))
                    (and origin file
                         #~(begin
                             (when (and (eq? '#$type 'bps) #$crc)
                               (let ((actual (bps-source-crc32 #$origin)))
                                 (unless (string=? actual #$crc)
                                   (error "romhack: source-crc32 does not match the patch footer"
                                          #$file #$crc actual))))
                             (copy-file #$origin
                                        (string-append dir "/" #$file))))))
                patches)
            (call-with-output-file (string-append dir "/romhack.scm")
              (lambda (port)
                (write '#$(romhack-record name version patches) port)
                (newline port)))))))
    (synopsis (or synopsis (string-append "Curated romhack: " name)))
    (description %romhack-description)
    (home-page home-page)
    (license license)))

;; The thin macro: capture the caller's source location and hand it to the
;; constructor, so the hack's package records its own file, not this one.
(define-syntax make-romhack
  (lambda (stx)
    (syntax-case stx ()
      ((_ arg ...)
       #`(make-romhack* #:location '#,(datum->syntax stx (syntax-source stx))
                        arg ...)))))
