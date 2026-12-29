;; The `guix romhack-build SOURCE TARGET' extension.  guix launches it inside the
;; user's pulled guix, so fold-packages sees the romhacks the user pulled and a
;; store connection is in hand.  It selects the entries whose source checksum
;; matches a ROM in SOURCE, realizes only those packages and flips in-process, and
;; applies the BPS patches.  The pure core is (interleaved romhacks build).  See
;; docs/adr/0023 and .scratch/romhacks/issues/04.

(define-module (guix extensions romhack-build)
  #:use-module (interleaved romhacks build)
  #:use-module (interleaved packages flips)
  #:use-module (guix packages)
  #:use-module (guix store)
  #:use-module (guix derivations)
  #:use-module (guix build utils)
  #:use-module (gnu packages)
  #:use-module (ice-9 binary-ports)
  #:use-module (ice-9 format)
  #:use-module (ice-9 match)
  #:export (guix-romhack-build romhack-packages realize-output))

(define (note fmt . args)
  (apply format (current-error-port) fmt args))

;; Every channel package that carries a romhack property.
(define (romhack-packages)
  (fold-packages
   (lambda (p acc)
     (if (assq-ref (package-properties p) 'romhack) (cons p acc) acc))
   '()))

;; Realize PKG through STORE and return its output path.  build-derivations
;; substitutes through the daemon, so a published output downloads instead of
;; building.
(define (realize-output store pkg)
  (let ((drv (run-with-store store (package->derivation pkg))))
    (build-derivations store (list drv))
    (derivation->output-path drv)))

;; The path of a patch file inside a realized romhack output.
(define (patch-path out pkg-name file)
  (string-append out "/share/romhacks/" pkg-name "/" file))

;; Resolve a ROM source to a real file path and call PROC with it.  A bare file is
;; used in place.  A zip entry is written to a temporary file under the state
;; directory, and that temp file is removed afterwards, even on an error.
(define (with-rom-file target rom-source proc)
  (if (string? rom-source)
      (proc rom-source)
      (match rom-source
        (('zip zip-path name)
         (let* ((dir (begin (mkdir-p (state-dir target)) (state-dir target)))
                (tmpl (string-copy (string-append dir "/extract-XXXXXX")))
                (port (mkstemp! tmpl)))
           (dynamic-wind
             (lambda () #f)
             (lambda ()
               (put-bytevector port (zip-entry-bytes zip-path name))
               (close-port port)
               (proc tmpl))
             (lambda ()
               (false-if-exception (close-port port))
               (when (file-exists? tmpl) (delete-file tmpl)))))))))

;; Apply one bps ENTRY, paired with its ROM source, for PKG, using FLIPS-BIN.  A
;; failure logs and returns #f, so one bad entry does not stop the run.  A zip ROM
;; source is extracted to a temp file first, which with-rom-file cleans up.
(define (apply-bps store flips-bin target pkg entry rom-source)
  (catch #t
    (lambda ()
      (let* ((out (realize-output store pkg))
             (bps (patch-path out (package-name pkg) (assq-ref entry 'file)))
             (dest (output-file target entry)))
        (with-rom-file target rom-source
          (lambda (rom)
            (if (zero? (status:exit-val (system* flips-bin "--apply" bps rom dest)))
                (begin (note "romhack-build: wrote ~a~%" dest) #t)
                (begin (note "romhack-build: flips failed for ~a~%" dest) #f))))))
    (lambda (key . args)
      (note "romhack-build: error on ~s: ~a ~s~%"
            (assq-ref entry 'output) key args)
      #f)))

(define (show-help)
  (display "Usage: guix romhack-build SOURCE TARGET [--rescan]\n")
  (display "Apply every applicable installed romhack to the ROMs in SOURCE.\n"))

;; Build every applicable romhack from SOURCE into TARGET.  RESCAN? forces a full
;; rehash of SOURCE.  A no-op checks the guix generation and the SOURCE fingerprint
;; first, so it never enumerates packages.  A missing SOURCE logs and returns.
(define (do-build source target rescan?)
  (if (not (file-exists? source))
      (note "romhack-build: SOURCE ~a does not exist, nothing to do~%" source)
      (let* ((rows (source-rows source))
             (gen (guix-generation))
             (fp (fingerprint-rows rows))
             (stamp (load-stamp target))
             (force? (or rescan? (stamp-outdated? stamp))))
        (if (and (not force?) (stamp-matches? stamp gen fp))
            (note "romhack-build: nothing changed, nothing to do~%")
            (begin
              (mkdir-p target)
              (let ((index
                     (call-with-values (lambda () (load-index target))
                       (lambda (saved-fp saved-idx)
                         (if (and (not force?) saved-fp saved-idx (string=? saved-fp fp))
                             saved-idx
                             (let ((idx (index-rows rows)))
                               (save-index target fp idx)
                               idx))))))
                (with-store store
                  (let ((flips-bin (string-append (realize-output store flips) "/bin/flips")))
                    (for-each
                     (lambda (pkg)
                       (let ((entries (assq-ref (package-properties pkg) 'romhack)))
                         (call-with-values (lambda () (match-plan entries index))
                           (lambda (bps recomp)
                             (for-each (lambda (pair)
                                         (apply-bps store flips-bin target pkg
                                                    (car pair) (cdr pair)))
                                       bps)
                             (for-each (lambda (e)
                                         (note "~a~%" (recomp-not-ready-message e)))
                                       recomp)))))
                     (romhack-packages))))
                (save-stamp target gen fp)
                (note "romhack-build: done~%")))))))

(define (guix-romhack-build . args)
  (let loop ((as args) (positional '()) (rescan #f))
    (match as
      (()
       (match (reverse positional)
         ((source target) (do-build source target rescan))
         (_ (show-help) (exit 1))))
      (((or "--help" "-h") _ ...) (show-help))
      (("--rescan" rest ...) (loop rest positional #t))
      ((a rest ...) (loop rest (cons a positional) rescan)))))
