;; Core of the romhack build tool.  These procedures carry no guix store and no
;; fold-packages, so they run under guix repl with no daemon, which the tests use.
;; The guix extension (guix extensions romhack-build) wraps them with discovery
;; and in-process realization.  See docs/adr/0023 and .scratch/romhacks/issues/04.

(define-module (interleaved romhacks build)
  #:use-module (rnrs bytevectors)
  #:use-module (ice-9 binary-ports)
  #:use-module (ice-9 ftw)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-13)
  #:use-module (gcrypt hash)
  #:export (crc32 crc32-hex crc32-file
            source-rows fingerprint-rows index-rows
            source-fingerprint build-source-index guix-generation
            make-stamp stamp-matches?
            match-plan recomp-not-ready-message output-file
            state-dir save-index load-index save-stamp load-stamp))

;; ---- CRC32 ----

;; The CRC32 lookup table for the reflected IEEE polynomial #xEDB88320.
(define crc32-table
  (let ((t (make-vector 256)))
    (let loop ((n 0))
      (when (< n 256)
        (let inner ((c n) (k 0))
          (if (< k 8)
              (inner (if (odd? c)
                         (logxor #xEDB88320 (ash c -1))
                         (ash c -1))
                     (+ k 1))
              (vector-set! t n c)))
        (loop (+ n 1))))
    t))

;; The CRC32 of a bytevector, as an integer in 0 to #xFFFFFFFF.
(define (crc32 bv)
  (let ((len (bytevector-length bv)))
    (let loop ((i 0) (crc #xFFFFFFFF))
      (if (< i len)
          (loop (+ i 1)
                (logxor (ash crc -8)
                        (vector-ref crc32-table
                                    (logand #xFF (logxor crc (bytevector-u8-ref bv i))))))
          (logxor crc #xFFFFFFFF)))))

;; The CRC32 of a bytevector, as an uppercase eight-digit hex string.  This
;; matches the source checksum a BPS patch stores in its footer.
(define (crc32-hex bv)
  (string-pad (string-upcase (number->string (crc32 bv) 16)) 8 #\0))

;; The CRC32 of a file's raw bytes, as an uppercase eight-digit hex string.
(define (crc32-file path)
  (crc32-hex (call-with-input-file path get-bytevector-all #:binary #t)))

;; ---- file walk and digests ----

;; A directory path with no trailing slash, so the relative path math is clean.
(define (strip-slash d)
  (if (and (> (string-length d) 1) (string-suffix? "/" d))
      (substring d 0 (- (string-length d) 1))
      d))

;; The regular files under DIR, as rows (abs-path rel-path size mtime).  It stats
;; each entry once, following symlinks.  It counts a symlink to a regular file and
;; recurses a symlinked directory, but a visited (device . inode) set over the
;; ancestor chain breaks any cycle.  A dangling symlink fails the stat, so the walk
;; skips it.
(define (source-rows dir)
  (let* ((base (strip-slash dir))
         (bst (false-if-exception (stat base))))
    (if (or (not bst) (not (eq? (stat:type bst) 'directory)))
        '()
        (let go ((d base)
                 (seen (list (cons (stat:dev bst) (stat:ino bst))))
                 (acc '()))
          (fold
           (lambda (name acc)
             (if (member name '("." ".."))
                 acc
                 (let* ((p (string-append d "/" name))
                        (st (false-if-exception (stat p))))
                   (cond
                    ((not st) acc)
                    ((eq? (stat:type st) 'directory)
                     (let ((id (cons (stat:dev st) (stat:ino st))))
                       (if (member id seen)
                           acc
                           (go p (cons id seen) acc))))
                    ((eq? (stat:type st) 'regular)
                     (cons (list p
                                 (substring p (+ 1 (string-length base)))
                                 (stat:size st)
                                 (stat:mtime st))
                           acc))
                    (else acc)))))
           acc
           (or (scandir d) '()))))))

;; A hex string for a bytevector, each byte two lowercase digits.
(define (bv->hex bv)
  (string-concatenate
   (map (lambda (b) (string-pad (number->string b 16) 2 #\0))
        (bytevector->u8-list bv))))

;; The digest of a list of strings: sort, join with newlines, then sha256 to hex.
;; Sorting makes the digest order-independent.
(define (digest-rows rows)
  (bv->hex (sha256 (string->utf8 (string-join (sort rows string<?) "\n")))))

;; The SOURCE fingerprint over pre-walked ROWS, a short digest over the relative
;; path, the size, and the modification time of each file.  It reads no file
;; content, so an unchanged fingerprint lets a caller reuse a saved index.
(define (fingerprint-rows rows)
  (digest-rows
   (map (lambda (row)
          (string-append (list-ref row 1)
                         (string #\nul) (number->string (list-ref row 2))
                         (string #\nul) (number->string (list-ref row 3))))
        rows)))

;; The SOURCE index over pre-walked ROWS, an alist from an uppercase CRC32 hex
;; string to a ROM path.  It reads each file to hash it, so a caller runs it only
;; when the fingerprint changed.  A duplicate checksum keeps both rows, and a
;; lookup returns the first.
(define (index-rows rows)
  (map (lambda (row) (cons (crc32-file (car row)) (car row))) rows))

;; The fingerprint and the index over DIR.  Each walks DIR once.  A caller that
;; needs both from one run calls source-rows once and feeds the two row procedures.
(define (source-fingerprint dir) (fingerprint-rows (source-rows dir)))
(define (build-source-index dir) (index-rows (source-rows dir)))

;; The pulled-guix generation, the target of ~/.config/guix/current.  A guix pull
;; repoints it, so a change means the catalog may have changed.  Reading it is
;; cheap, so a no-op run reads it instead of enumerating packages.  A missing link
;; gives #f.
(define* (guix-generation #:optional
                          (link (string-append (or (getenv "HOME") "")
                                               "/.config/guix/current")))
  (false-if-exception (readlink link)))

;; ---- stamp ----

(define (make-stamp generation fingerprint)
  `((generation . ,generation) (fingerprint . ,fingerprint)))

;; True when STAMP records the same guix generation and the same SOURCE
;; fingerprint, so a rerun does nothing and skips enumerating packages.
(define (stamp-matches? stamp generation fingerprint)
  (and (pair? stamp)
       (equal? (assq-ref stamp 'generation) generation)
       (equal? (assq-ref stamp 'fingerprint) fingerprint)))

;; ---- matching ----

;; Split ENTRIES against INDEX into the work to do.  It returns two values.  The
;; first is the bps plan, a list of (entry . rom-path) for each bps entry whose
;; source checksum is present in SOURCE.  The second is the recomp entries, which
;; the extension sends to the ticket 07 seam.  An entry with no matching ROM, and
;; an entry of an unknown type, fall out of both lists.
(define (match-plan entries index)
  (let loop ((es entries) (bps '()) (recomp '()))
    (if (null? es)
        (values (reverse bps) (reverse recomp))
        (let* ((e (car es)) (type (assq-ref e 'type)))
          (cond
           ((eq? type 'recomp) (loop (cdr es) bps (cons e recomp)))
           ((eq? type 'bps)
            (let ((rom (assoc-ref index (assq-ref e 'source-crc32))))
              (if rom
                  (loop (cdr es) (cons (cons e rom) bps) recomp)
                  (loop (cdr es) bps recomp))))
           (else (loop (cdr es) bps recomp)))))))

;; The log line for a recomp entry the tool defers to ticket 07.
(define (recomp-not-ready-message entry)
  (string-append "romhack-build: the recomp path is not ready yet, skipping "
                 (or (assq-ref entry 'output) "a recomp entry")))

;; The output ROM path for ENTRY under TARGET-DIR.  The output field is the full
;; filename, so TARGET stays flat.
(define (output-file target-dir entry)
  (string-append (strip-slash target-dir) "/" (assq-ref entry 'output)))

;; ---- state on disk ----

(define (state-dir target) (string-append (strip-slash target) "/.romhack-build"))

;; Make DIR and every missing parent.
(define (mkdir-p dir)
  (unless (file-exists? dir)
    (mkdir-p (dirname dir))
    (mkdir dir)))

;; Write the SOURCE index under TARGET, with the fingerprint it belongs to.
(define (save-index target fingerprint index)
  (let ((dir (state-dir target)))
    (mkdir-p dir)
    (call-with-output-file (string-append dir "/index.scm")
      (lambda (p)
        (write `((fingerprint . ,fingerprint) (entries . ,index)) p)
        (newline p)))))

;; Read the saved SOURCE index under TARGET.  It returns two values, the saved
;; fingerprint and the index.  A fresh TARGET returns #f and #f.
(define (load-index target)
  (let ((f (string-append (state-dir target) "/index.scm")))
    (if (file-exists? f)
        (let ((data (call-with-input-file f read)))
          (values (assq-ref data 'fingerprint) (assq-ref data 'entries)))
        (values #f #f))))

;; Write the stamp under TARGET.
(define (save-stamp target generation fingerprint)
  (let ((dir (state-dir target)))
    (mkdir-p dir)
    (call-with-output-file (string-append dir "/stamp.scm")
      (lambda (p) (write (make-stamp generation fingerprint) p) (newline p)))))

;; Read the stamp under TARGET, or #f when none is written.
(define (load-stamp target)
  (let ((f (string-append (state-dir target) "/stamp.scm")))
    (and (file-exists? f) (call-with-input-file f read))))
