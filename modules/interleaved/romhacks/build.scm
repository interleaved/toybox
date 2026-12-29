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
  #:use-module (zlib)
  #:export (crc32 crc32-hex crc32-file
            source-rows fingerprint-rows index-rows
            source-fingerprint build-source-index guix-generation
            make-stamp stamp-matches?
            match-plan recomp-not-ready-message output-file
            zip-file? zip-entries zip-entry-bytes
            state-dir save-index load-index save-stamp load-stamp
            stamp-outdated?))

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

;; A 32-bit CRC as an uppercase eight-digit hex string.  This is the index key
;; format and the form a BPS patch stores as its source checksum.
(define (int->crc-hex n)
  (string-pad (string-upcase (number->string n 16)) 8 #\0))

;; The CRC32 of a bytevector, as an uppercase eight-digit hex string.
(define (crc32-hex bv)
  (int->crc-hex (crc32 bv)))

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

;; ---- zip archives ----

;; A zip entry's stored CRC32 runs over the entry's uncompressed data, with the
;; same reflected polynomial crc32 uses.  So the tool reads the stored CRC32 from
;; the central directory and matches it against a patch source checksum, with no
;; decompression.  See docs/adr/0023 and .scratch/romhacks/issues/11.

(define %zip-lfh-sig  #x04034b50)   ;local file header
(define %zip-cdfh-sig #x02014b50)   ;central directory file header
(define %zip-eocd-sig #x06054b50)   ;end of central directory record
(define %zip-magic (u8-list->bytevector (list #x50 #x4b #x03 #x04)))

(define (u16-ref bv off) (bytevector-u16-ref bv off (endianness little)))
(define (u32-ref bv off) (bytevector-u32-ref bv off (endianness little)))

;; True when PATH begins with the zip local-header signature.  The walk tests this
;; in the index step only, so the no-op path never opens a file.
(define (zip-file? path)
  (catch #t
    (lambda ()
      (call-with-input-file path
        (lambda (port) (equal? (get-bytevector-n port 4) %zip-magic))
        #:binary #t))
    (lambda _ #f)))

;; Scan the tail of a zip for the end-of-central-directory record.  Returns a list
;; of the central directory offset and the entry count, or #f when none is found.
(define (zip-find-eocd port size)
  (let* ((tail (min size (+ 22 65535)))
         (start (- size tail)))
    (seek port start SEEK_SET)
    (let ((buf (get-bytevector-n port tail)))
      (let loop ((i (- (bytevector-length buf) 22)))
        (cond ((< i 0) #f)
              ((= (u32-ref buf i) %zip-eocd-sig)
               (list (u32-ref buf (+ i 16)) (u16-ref buf (+ i 10))))
              (else (loop (- i 1))))))))

;; The entries of the zip at PATH, each an alist of name, method, crc (uppercase
;; hex), csize, usize, and the local-header offset.  It reads the central
;; directory only, so it decompresses nothing.
(define (zip-entries path)
  (call-with-port (open-input-file path #:binary #t)
    (lambda (port)
      (let* ((size (seek port 0 SEEK_END))
             (eocd (zip-find-eocd port size)))
        (unless eocd (error "romhack-build: no zip end record" path))
        (let ((cd-off (car eocd)) (total (cadr eocd)))
          (seek port cd-off SEEK_SET)
          (let loop ((k 0) (acc '()))
            (if (>= k total)
                (reverse acc)
                (let ((hdr (get-bytevector-n port 46)))
                  (when (or (eof-object? hdr)
                            (< (bytevector-length hdr) 46)
                            (not (= (u32-ref hdr 0) %zip-cdfh-sig)))
                    (error "romhack-build: bad zip central header" path))
                  (let* ((method (u16-ref hdr 10))
                         (crc    (u32-ref hdr 16))
                         (csize  (u32-ref hdr 20))
                         (usize  (u32-ref hdr 24))
                         (nlen   (u16-ref hdr 28))
                         (elen   (u16-ref hdr 30))
                         (clen   (u16-ref hdr 32))
                         (loff   (u32-ref hdr 42))
                         (name   (utf8->string (get-bytevector-n port nlen))))
                    (seek port (+ elen clen) SEEK_CUR)
                    (loop (+ k 1)
                          (cons (list (cons 'name name)
                                      (cons 'method method)
                                      (cons 'crc (int->crc-hex crc))
                                      (cons 'csize csize)
                                      (cons 'usize usize)
                                      (cons 'offset loff))
                                acc)))))))))))

;; Inflate a raw deflate bytevector (zip method 8), which carries no zlib or gzip
;; header.  guile-zlib's 'deflate format is raw deflate.
(define (zip-raw-inflate bv)
  (call-with-port (make-zlib-input-port (open-bytevector-input-port bv)
                                        #:format 'deflate)
    get-bytevector-all))

;; The uncompressed bytes of the entry named NAME in the zip at ZIP-PATH.  It
;; reads a stored entry (method 0) directly and inflates a deflate entry (method
;; 8).  Any other method raises, so the caller logs and skips.
(define (zip-entry-bytes zip-path name)
  (let ((entry (find (lambda (e) (string=? (assq-ref e 'name) name))
                     (zip-entries zip-path))))
    (unless entry (error "romhack-build: zip entry not found" name zip-path))
    (call-with-port (open-input-file zip-path #:binary #t)
      (lambda (port)
        (seek port (assq-ref entry 'offset) SEEK_SET)
        (let ((lfh (get-bytevector-n port 30)))
          (when (or (eof-object? lfh) (not (= (u32-ref lfh 0) %zip-lfh-sig)))
            (error "romhack-build: bad zip local header" zip-path))
          (seek port (+ (u16-ref lfh 26) (u16-ref lfh 28)) SEEK_CUR)
          (let ((data (get-bytevector-n port (assq-ref entry 'csize)))
                (method (assq-ref entry 'method)))
            (cond ((= method 0) data)
                  ((= method 8) (zip-raw-inflate data))
                  (else (error "romhack-build: unsupported zip method"
                               method name)))))))))

;; The ROM sources a SOURCE row contributes.  A bare file yields one pair from its
;; content CRC32 to its path.  A zip yields one pair per file entry, from the
;; stored CRC32 to a (zip zip-path entry-name) ROM source.  A corrupt zip logs and
;; yields none, so one bad archive never stops the walk.
(define (rom-sources-for row)
  (let ((abs (car row)))
    (if (zip-file? abs)
        (catch #t
          (lambda ()
            (map (lambda (e)
                   (cons (assq-ref e 'crc)
                         (list 'zip abs (assq-ref e 'name))))
                 (filter (lambda (e)
                           (not (string-suffix? "/" (assq-ref e 'name))))
                         (zip-entries abs))))
          (lambda (key . args)
            (simple-format (current-error-port)
                           "romhack-build: cannot read zip ~A, skipping~%" abs)
            '()))
        (list (cons (crc32-file abs) abs)))))

;; The SOURCE index over pre-walked ROWS, an alist from an uppercase CRC32 hex
;; string to a ROM source.  A bare file maps to its path.  A zip entry maps to a
;; (zip zip-path entry-name) list.  It reads content only on this path, so a
;; caller runs it only when the fingerprint changed.  A duplicate checksum keeps
;; both rows, and a lookup returns the first.
(define (index-rows rows)
  (append-map rom-sources-for rows))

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

;; The on-disk state format version.  It marks the index encoding, which gained
;; the zip ROM source in version 2.  The stamp carries it, not the index, so the
;; no-op path reads only the small stamp and never parses the index.  An older or
;; absent version fails stamp-matches?, so an upgrade rehashes a zipped SOURCE once.
(define state-format-version 2)

(define (make-stamp generation fingerprint)
  `((version . ,state-format-version)
    (generation . ,generation)
    (fingerprint . ,fingerprint)))

;; True when STAMP records the current state format, the same guix generation, and
;; the same SOURCE fingerprint, so a rerun does nothing and skips the index.  An
;; older or absent version fails here, which forces one rehash after an upgrade.
(define (stamp-matches? stamp generation fingerprint)
  (and (pair? stamp)
       (equal? (assq-ref stamp 'version) state-format-version)
       (equal? (assq-ref stamp 'generation) generation)
       (equal? (assq-ref stamp 'fingerprint) fingerprint)))

;; True when STAMP predates the current state format, so the run must rehash the
;; index even when the fingerprint is unchanged.  An absent stamp is not outdated,
;; because a fresh TARGET rebuilds on its own.
(define (stamp-outdated? stamp)
  (and (pair? stamp)
       (not (equal? (assq-ref stamp 'version) state-format-version))))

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

;; Write the SOURCE index under TARGET, with the fingerprint it belongs to.  The
;; format version lives in the stamp, not here, so the no-op path never parses
;; this file.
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
