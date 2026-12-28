;; The Guix Home service that runs the romhack build tool for a user.  It runs the
;; tool on an mcron timer and once at login, never at reconfigure, because a run
;; can realize romhacks and flips, which would slow or break a reconfigure.
;;
;; The job invokes the user's live pulled guix at ~/.config/guix/current, not the
;; guix on PATH, which may be the system guix with no channels.  That makes
;; fold-packages see the romhacks the user pulled, and it picks up a later guix
;; pull on the next tick with no reconfigure.  A missing link means the user never
;; pulled the channel, so the wrapper logs and exits clean.  See docs/adr/0023 and
;; .scratch/romhacks/issues/06.  The user manual is manual/romhack-build.md.

(define-module (interleaved home services romhack-build)
  #:use-module (gnu services)
  #:use-module (gnu services shepherd)
  #:use-module (gnu home services)
  #:use-module (gnu home services mcron)
  #:use-module (gnu home services shepherd)
  #:use-module (guix gexp)
  #:use-module (guix records)
  #:export (home-romhack-build-configuration
            home-romhack-build-configuration?
            home-romhack-build-configuration-source
            home-romhack-build-configuration-target
            home-romhack-build-configuration-schedule
            home-romhack-build-service-type))

;; The default TARGET, the XDG data path for the patched ROMs.
(define (default-target)
  (string-append (or (getenv "XDG_DATA_HOME")
                     (string-append (or (getenv "HOME") "") "/.local/share"))
                 "/romhacks"))

(define-record-type* <home-romhack-build-configuration>
  home-romhack-build-configuration make-home-romhack-build-configuration
  home-romhack-build-configuration?
  ;; The ROM directory to scan.  Required, because no path fits every user.
  (source   home-romhack-build-configuration-source)
  ;; Where the patched ROMs land.  Defaults to the XDG data path.
  (target   home-romhack-build-configuration-target
            (default (default-target)))
  ;; An mcron time specification.  Defaults to every minute.
  (schedule home-romhack-build-configuration-schedule
            (default "* * * * *")))

;; A wrapper that invokes the user's live pulled guix.  Both the timer and the
;; login one-shot run this, so the guix-resolution and the not-pulled handling
;; live in one place.
(define (romhack-build-program config)
  (program-file
   "romhack-build-run"
   #~(let ((guix (string-append (getenv "HOME") "/.config/guix/current/bin/guix")))
       (if (file-exists? guix)
           (exit (status:exit-val
                  (system* guix "romhack-build"
                           #$(home-romhack-build-configuration-source config)
                           #$(home-romhack-build-configuration-target config))))
           (begin
             (format (current-error-port)
                     "romhack-build: ~a is absent; run guix pull to get the channel~%"
                     guix)
             (exit 0))))))

;; The mcron timer job, on the configured schedule.
(define (romhack-build-mcron-jobs config)
  (list #~(job #$(home-romhack-build-configuration-schedule config)
               #$(romhack-build-program config))))

;; The login one-shot.  The home shepherd starts it once at session start, as a
;; forked process, so it never blocks the shepherd.
(define (romhack-build-shepherd-services config)
  (list (shepherd-service
         (provision '(romhack-build))
         (documentation "Apply romhacks to the user's ROMs once at login.")
         (one-shot? #t)
         (auto-start? #t)
         (start #~(make-forkexec-constructor
                   (list #$(romhack-build-program config))))
         (stop #~(make-kill-destructor)))))

(define home-romhack-build-service-type
  (service-type
   (name 'home-romhack-build)
   (extensions
    (list (service-extension home-mcron-service-type
                             romhack-build-mcron-jobs)
          (service-extension home-shepherd-service-type
                             romhack-build-shepherd-services)))
   (description
    "Apply romhacks to a user's ROMs on a timer and once at login.")))
