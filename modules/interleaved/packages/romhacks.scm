(define-module (interleaved packages romhacks)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (interleaved packages romhacks shared))

;; The curated romhacks.  Each is built by make-romhack from the shared module
;; (interleaved packages romhacks shared).  A romhack ships curated BPS patches
;; only, never a ROM.  See docs/adr/0019 and .scratch/romhacks/issues/03.

;; The ship-only-the-patch license for a fan ROM hack.  The author's site states no
;; software license, so this names the source and the ship-only-the-patch boundary.
(define %soul-gold-license
  (license:license
   "Pokemon Soul Gold patch"
   "https://pokemonsoulgold.com/"
   "A fan-made ROM patch distributed from the author's site. The channel ships only
the patch, and the user supplies the base ROM."))

(define %soul-gold-version "1.2.1")

;; One arch-independent row: a BPS patch is the same file on every system.  The
;; refresh rewrite-arch stage rewrites this hash, and the version above, from the
;; Eemeliri/soulgold GitHub release.  See ci/refresh/romhacks.sexp.
(define %soul-gold-releases
  '(("any" "any" "00paknz1arv1v5b2v5ylknmcrf6z3qmgsywkh7y1c1ykp3398hf1")))

(define %soul-gold-patch
  (origin
    (method url-fetch)
    (uri (string-append "https://github.com/Eemeliri/soulgold/releases/download/"
                        %soul-gold-version "/soulgold.bps"))
    (file-name (string-append "soulgold-" %soul-gold-version ".bps"))
    (sha256 (base32 (caddar %soul-gold-releases)))))

;; The tracer: one BPS patch against Pokemon Emerald, the TrashMan dump.  The source
;; CRC32 1F1C08FB is the base ROM the patch expects, read from the patch footer and
;; checked at build time.  The patch comes from the Eemeliri/soulgold GitHub
;; release, which the refresh tracks.
(define-public pokemon-soul-gold
  (make-romhack
   #:name "pokemon-soul-gold"
   #:version %soul-gold-version
   #:synopsis "Pokemon Soul Gold, a Pokemon Emerald romhack patch"
   #:home-page "https://github.com/Eemeliri/soulgold"
   #:license %soul-gold-license
   #:patches
   (list (romhack-patch
          #:output "Pokemon Soul Gold.gba"
          #:base "Pokemon Emerald, the TrashMan dump"
          #:source-crc32 "1F1C08FB"
          #:type 'bps
          #:file "soulgold.bps"
          #:origin %soul-gold-patch))))

;; Pokemon Pure RGB, a Gen 1 overhaul.  It ships three BPS patches, one per base
;; ROM: PureRed against Pokemon Red, and PureBlue and PureGreen against Pokemon Blue.
;; The refresh tracks the Vortyne/pureRGB GitHub release.  See ci/refresh/romhacks.sexp.
(define %pure-rgb-license
  (license:license
   "PureRGB patch"
   "https://github.com/Vortyne/pureRGB"
   "A fan-made ROM patch from the PureRGB project. The channel ships only the
patches, and the user supplies the base ROMs."))

(define %pure-rgb-version "2.7.8")

;; One row per patch.  The suffix is the asset discriminator the refresh fills into
;; the asset name: Red, Blue, or Green.  The system field is unused for a romhack, so
;; it reads "any".  rewrite-arch rewrites the version above and these three hashes.
(define %pure-rgb-releases
  '(("any" "Red"   "1hk9d24p5c510kq9x3ll4h58afyzisv0kgqsjzi17skfb8f6hi06")
    ("any" "Blue"  "08iz9rjmk91813c54qbhh0jz15ksfnzfvi4j97qrdk3pabxqmk1y")
    ("any" "Green" "1mx985lfrwh41i167z7ba73lzv9crjlhg7dwshrahs8lnck98bl8")))

;; The sha256 for a Pure RGB patch, by its suffix.
(define (pure-rgb-hash suffix)
  (assoc-ref (map (lambda (r) (cons (cadr r) (caddr r))) %pure-rgb-releases)
             suffix))

;; The origin for one Pure RGB patch, built from the version and the suffix.
(define (pure-rgb-origin suffix)
  (origin
    (method url-fetch)
    (uri (string-append "https://github.com/Vortyne/pureRGB/releases/download/v"
                        %pure-rgb-version "/Pokemon_Pure" suffix "_v"
                        %pure-rgb-version ".bps"))
    (file-name (string-append "Pokemon_Pure" suffix "-" %pure-rgb-version ".bps"))
    (sha256 (base32 (pure-rgb-hash suffix)))))

(define-public pokemon-pure-rgb
  (make-romhack
   #:name "pokemon-pure-rgb"
   #:version %pure-rgb-version
   #:synopsis "Pokemon Pure RGB, a Gen 1 overhaul romhack"
   #:home-page "https://github.com/Vortyne/pureRGB"
   #:license %pure-rgb-license
   #:patches
   (list (romhack-patch
          #:output "Pokemon PureRed.gbc"
          #:base "Pokemon Red (English)"
          #:source-crc32 "9F7FDD53"
          #:type 'bps
          #:file "Pokemon_PureRed.bps"
          #:origin (pure-rgb-origin "Red"))
         (romhack-patch
          #:output "Pokemon PureBlue.gbc"
          #:base "Pokemon Blue (English)"
          #:source-crc32 "D6DA8A1A"
          #:type 'bps
          #:file "Pokemon_PureBlue.bps"
          #:origin (pure-rgb-origin "Blue"))
         (romhack-patch
          #:output "Pokemon PureGreen.gbc"
          #:base "Pokemon Blue (English)"
          #:source-crc32 "D6DA8A1A"
          #:type 'bps
          #:file "Pokemon_PureGreen.bps"
          #:origin (pure-rgb-origin "Green")))))
