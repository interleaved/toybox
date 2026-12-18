(define-module (guix import claude-code)
  #:use-module (guix upstream)
  #:use-module (guix packages)
  #:use-module (guix http-client)
  #:use-module (web uri)
  #:use-module (ice-9 textual-ports)
  #:use-module (ice-9 regex)
  #:use-module (ice-9 format)
  #:use-module (srfi srfi-13)
  #:export (%claude-code-updater))

;; A guix refresh updater for the claude-code package.  Claude Code downloads from
;; downloads.claude.ai, which no stock updater recognizes, so the channel ships this
;; one.  guix refresh folds a public <upstream-updater> from a (guix import ...)
;; module into its updater list, so guix refresh --type=claude-code -u reaches it.
;; The refresh workflow runs guix refresh through a store-path guix, so this module
;; is discovered on the load path.  See docs/adr/0016 and refresh ticket 06.

(define %base "https://downloads.claude.ai/claude-code-releases")

;; A release version reads as dotted digits, for example 2.1.352.
(define %version-rx (make-regexp "^[0-9]+(\\.[0-9]+)+$"))

;; http-fetch does not retry, so a transient comms failure would fail the day's
;; refresh.  Retry with exponential backoff, and re-raise the last error, so a
;; blip is absorbed, but a gone endpoint still fails loudly.
(define %fetch-attempts 5)

(define (with-retries thunk)
  (let loop ((attempt 1))
    (catch #t
      thunk
      (lambda (key . args)
        (when (>= attempt %fetch-attempts)
          (apply throw key args))
        (format (current-error-port)
                "claude-code updater: /latest attempt ~a failed, retrying...~%"
                attempt)
        (sleep (expt 2 (- attempt 1)))  ; 1, 2, 4, 8 seconds
        (loop (+ attempt 1))))))

(define (fetch-latest)
  "Fetch the /latest body, retrying a comms failure with backoff.  A 30 second
connection timeout keeps a hung connection from blocking the refresh."
  (with-retries
   (lambda ()
     (let* ((port (http-fetch (string->uri (string-append %base "/latest"))
                              #:timeout 30))
            (body (get-string-all port)))
       (close-port port)
       (string-trim-both body)))))

(define (latest-version)
  "Read /latest and return the current version string.  Error unless the body is a
dotted version, so a stray 200 error page fails loudly, not as a bogus version."
  (let ((body (fetch-latest)))
    (unless (regexp-exec %version-rx body)
      (error "claude-code updater: /latest did not return a version:" body))
    body))

(define (claude-code-package? package)
  (string=? (package-name package) "claude-code"))

(define* (claude-code-import package #:key version partial-version?)
  "Return an <upstream-source> for claude-code.  Use VERSION when given, else the
latest from /latest.  The URL names the versioned claude.zst, so guix refresh
downloads it and computes the new hash.  /latest returns one version, so
PARTIAL-VERSION? has no meaning here, and the import accepts but ignores it."
  (let ((v (or version (latest-version))))
    (upstream-source
     (package (package-name package))
     (version v)
     (urls (list (string-append %base "/" v "/linux-x64/claude.zst"))))))

(define %claude-code-updater
  (upstream-updater
   (name 'claude-code)
   (description "Track Claude Code releases via the /latest endpoint.")
   (pred claude-code-package?)
   (import claude-code-import)))
