;; A Guix system service that runs VictoriaLogs, the single-node log database, and
;; optionally runs vmauth in front of it as a gate.  One service-type composes both,
;; so an operator adds one service to a host.
;;
;; The defaults are an ungated loopback database: VictoriaLogs binds 127.0.0.1:9428
;; with no auth, reachable only by users on the host.  Native Basic Auth and the
;; vmauth gate are both off until the operator sets their fields.  A credential
;; never enters the store: the native password reads from a host file through the
;; -httpAuth.password=file:// form, and vmauth reads its credentials from its own
;; -auth.config file.  The record models the flags a single-node operator always
;; sets and routes every other flag through extra-options.
;;
;; See .scratch/logging/issues/03-victorialogs-service.md for the design, and
;; GLOSSARY.md for the terms log database, log gate, and log stack.

(define-module (interleaved services victoria-logs)
  #:use-module (gnu services)
  #:use-module (gnu services shepherd)
  #:use-module (gnu system shadow)
  #:use-module (gnu packages admin)
  #:use-module (guix gexp)
  #:use-module (guix records)
  #:use-module (interleaved packages victoria-metrics)
  #:export (victoria-logs-configuration
            victoria-logs-configuration?
            victoria-logs-configuration-package
            victoria-logs-configuration-data-directory
            victoria-logs-configuration-retention
            victoria-logs-configuration-listen-address
            victoria-logs-configuration-basic-auth-username
            victoria-logs-configuration-basic-auth-password-file
            victoria-logs-configuration-extra-options
            victoria-logs-configuration-user
            victoria-logs-configuration-group
            victoria-logs-configuration-vmauth
            vmauth-configuration
            vmauth-configuration?
            vmauth-configuration-package
            vmauth-configuration-auth-config
            vmauth-configuration-listen-address
            vmauth-configuration-extra-options
            vmauth-configuration-environment-file
            vmauth-configuration-user
            vmauth-configuration-group
            victoria-logs-flags
            vmauth-flags
            victoria-logs-service-type))

;; The optional gate.  When a victoria-logs-configuration carries one of these, the
;; service runs vmauth in front of the database.  The auth-config is a host file
;; path, so the credentials stay off the store.
(define-record-type* <vmauth-configuration>
  vmauth-configuration make-vmauth-configuration
  vmauth-configuration?
  (package      vmauth-configuration-package      (default vmutils))
  ;; Path to the vmauth YAML auth config on the host.  Required for the gate.
  (auth-config  vmauth-configuration-auth-config  (default #f))
  ;; The front-door listen address.  vmauth's own default is :8427.
  (listen-address vmauth-configuration-listen-address (default ":8427"))
  (extra-options vmauth-configuration-extra-options (default '()))
  ;; A host file of KEY=VALUE lines.  The service reads it at start and adds the
  ;; lines to the vmauth process environment.  vmauth expands a %{KEY} reference
  ;; in its auth config from this environment, so a password stays out of the auth
  ;; config and out of the store.  #f adds nothing.
  (environment-file vmauth-configuration-environment-file (default #f))
  (user         vmauth-configuration-user         (default "vmauth"))
  (group        vmauth-configuration-group        (default "vmauth")))

(define-record-type* <victoria-logs-configuration>
  victoria-logs-configuration make-victoria-logs-configuration
  victoria-logs-configuration?
  (package        victoria-logs-configuration-package        (default victoria-logs))
  (data-directory victoria-logs-configuration-data-directory (default "/var/lib/victoria-logs"))
  (retention      victoria-logs-configuration-retention      (default "30d"))
  ;; Loopback by default, so an ungated instance stays off the network.
  (listen-address victoria-logs-configuration-listen-address (default "127.0.0.1:9428"))
  ;; Native Basic Auth.  Off while the username is #f.  The password reads from a
  ;; host file, never a store literal.
  (basic-auth-username      victoria-logs-configuration-basic-auth-username      (default #f))
  (basic-auth-password-file victoria-logs-configuration-basic-auth-password-file (default #f))
  ;; The escape hatch for every flag the record does not model.
  (extra-options  victoria-logs-configuration-extra-options  (default '()))
  (user           victoria-logs-configuration-user           (default "victoria-logs"))
  (group          victoria-logs-configuration-group          (default "victoria-logs"))
  ;; #f leaves the gate off.  A <vmauth-configuration> turns it on.
  (vmauth         victoria-logs-configuration-vmauth         (default #f)))

;; The victoria-logs command-line flags from CONFIG, as a plain list of strings.
;; This is the tested seam.  The modeled flags come first, in a fixed order, then
;; the optional auth flags, then the extra-options escape hatch last.
(define (victoria-logs-flags config)
  (append
   (list (string-append "-storageDataPath=" (victoria-logs-configuration-data-directory config))
         (string-append "-retentionPeriod=" (victoria-logs-configuration-retention config))
         (string-append "-httpListenAddr=" (victoria-logs-configuration-listen-address config)))
   (let ((user (victoria-logs-configuration-basic-auth-username config)))
     (if user (list (string-append "-httpAuth.username=" user)) '()))
   (let ((file (victoria-logs-configuration-basic-auth-password-file config)))
     (if file (list (string-append "-httpAuth.password=file://" file)) '()))
   (victoria-logs-configuration-extra-options config)))

;; The vmauth command-line flags from CONFIG, as a plain list of strings.
(define (vmauth-flags config)
  (append
   (list (string-append "-auth.config=" (vmauth-configuration-auth-config config))
         (string-append "-httpListenAddr=" (vmauth-configuration-listen-address config)))
   (vmauth-configuration-extra-options config)))

(define (victoria-logs-shepherd-service config)
  (shepherd-service
   (provision '(victoria-logs))
   (requirement '(networking user-processes))
   (documentation "VictoriaLogs log database.")
   (start #~(make-forkexec-constructor
             (list #$(file-append (victoria-logs-configuration-package config)
                                  "/bin/victoria-logs")
                   #$@(victoria-logs-flags config))
             #:user #$(victoria-logs-configuration-user config)
             #:group #$(victoria-logs-configuration-group config)
             #:log-file "/var/log/victoria-logs.log"))
   (stop #~(make-kill-destructor))))

;; The process environment for a service.  With no ENVIRONMENT-FILE the process
;; inherits the shepherd environment.  With one, the service reads it at start, as
;; root before the fork, and adds each KEY=VALUE line.  A blank line and a line
;; that starts with "#" are skipped, and a line needs a "=" to count.  The read
;; happens at shepherd config load, so an edit needs a reconfigure or a reload.
(define (environment-gexp environment-file)
  (if environment-file
      #~(append (environ)
                (filter (lambda (line)
                          (and (positive? (string-length line))
                               (not (char=? #\# (string-ref line 0)))
                               (string-index line #\=)))
                        (string-split
                         (call-with-input-file #$environment-file
                           (@ (ice-9 textual-ports) get-string-all))
                         #\newline)))
      #~(environ)))

(define (vmauth-shepherd-service vmc)
  (shepherd-service
   (provision '(vmauth))
   (requirement '(networking user-processes victoria-logs))
   (documentation "vmauth gate in front of VictoriaLogs.")
   (start #~(make-forkexec-constructor
             (list #$(file-append (vmauth-configuration-package vmc) "/bin/vmauth")
                   #$@(vmauth-flags vmc))
             #:user #$(vmauth-configuration-user vmc)
             #:group #$(vmauth-configuration-group vmc)
             #:environment-variables
             #$(environment-gexp (vmauth-configuration-environment-file vmc))
             #:log-file "/var/log/vmauth.log"))
   (stop #~(make-kill-destructor))))

(define (victoria-logs-shepherd-services config)
  (cons (victoria-logs-shepherd-service config)
        (let ((vmc (victoria-logs-configuration-vmauth config)))
          (if vmc (list (vmauth-shepherd-service vmc)) '()))))

;; A system user and group for a service account, with no login.
(define (service-account user group comment)
  (list (user-group (name group) (system? #t))
        (user-account
         (name user)
         (group group)
         (system? #t)
         (comment comment)
         (home-directory "/var/empty")
         (shell (file-append shadow "/sbin/nologin")))))

(define (victoria-logs-accounts config)
  (append
   (service-account (victoria-logs-configuration-user config)
                    (victoria-logs-configuration-group config)
                    "VictoriaLogs service user")
   (let ((vmc (victoria-logs-configuration-vmauth config)))
     (if vmc
         (service-account (vmauth-configuration-user vmc)
                          (vmauth-configuration-group vmc)
                          "vmauth service user")
         '()))))

;; Create the data directory and hand it to the service user.
(define (victoria-logs-activation config)
  (let ((dir (victoria-logs-configuration-data-directory config))
        (user (victoria-logs-configuration-user config)))
    #~(begin
        (use-modules (guix build utils))
        (let ((pw (getpwnam #$user)))
          (mkdir-p #$dir)
          (chown #$dir (passwd:uid pw) (passwd:gid pw))
          (chmod #$dir #o750)))))

(define victoria-logs-service-type
  (service-type
   (name 'victoria-logs)
   (extensions
    (list (service-extension shepherd-root-service-type
                             victoria-logs-shepherd-services)
          (service-extension account-service-type
                             victoria-logs-accounts)
          (service-extension activation-service-type
                             victoria-logs-activation)))
   (default-value (victoria-logs-configuration))
   (description
    "Run VictoriaLogs, the single-node log database, and optionally run vmauth in
front of it as a gate.")))
