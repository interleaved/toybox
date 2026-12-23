(define-module (interleaved packages engram)
  #:use-module (guix packages)
  #:use-module (guix download)
  #:use-module (guix git-download)
  #:use-module (guix gexp)
  #:use-module (guix build-system gnu)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages clojure)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages java)
  #:use-module (ice-9 match))

;; engram is a Clojure memory server.  It builds with clojure tools.build into an
;; uberjar that runs on the JVM.  A Guix build sandbox has no network, so this
;; packages vendors every Maven dependency in a sibling lock and assembles them
;; into an offline Maven repository.  The build drives the project's own build.clj
;; against that repository on OpenJDK 21.  See docs/adr/0014 and the engram ticket.

(define %engram-version "1.0.121")
;; The release workflow tags the release commit v<version>, so the tag names the
;; version.  build.clj derives the version from git-count-revs, which needs a
;; .git directory the git checkout drops.  So the build substitutes this count.
(define %engram-commit "1c4457a1bcb38bd629fec0977ddb7101096a154d")
(define %engram-commit-count "121")

;; Read the lock from the package's aux subdirectory.  Each entry is
;; (group artifact version file hash).  Resolve it on the module load path, so it
;; is found under both -L modules and guix pull.  See github-runner.scm.
(define %engram-deps
  (call-with-input-file
      (search-path %load-path "interleaved/packages/engram/engram-deps.lock")
    read))

(define (dep->union-entry entry)
  (match entry
    ((group artifact version file hash)
     (let ((path (string-append
                  (string-join (string-split group #\.) "/")
                  "/" artifact "/" version "/" file)))
       (list path
             (origin
               (method url-fetch)
               (uri (map (lambda (base) (string-append base path))
                         '("https://repo1.maven.org/maven2/"
                           "https://repo.clojars.org/")))
               (file-name file)
               (sha256 (base32 hash))))))))

(define engram-maven-repo
  (file-union (string-append "engram-maven-repo-" %engram-version)
              (map dep->union-entry %engram-deps)))

;; The :test alias pulls the test runner as a git dependency.  tools.deps reads a
;; git dependency from a GITLIBS checkout cache, not the Maven repository, so the
;; build stages this origin into that layout.
(define %test-runner-commit "dfb30dd6605cb6c0efc275e1df1736f6e90d4d73")
(define test-runner
  (origin
    (method git-fetch)
    (uri (git-reference
          (url "https://github.com/cognitect-labs/test-runner")
          (commit %test-runner-commit)))
    (file-name "test-runner-dfb30dd-checkout")
    (sha256
     (base32 "17i8kn359qq016rg8gnq8b4s35y2pf6n0zcfkv5g8d69s7wmshrx"))))

;; The engram wrapper, a shell file in the package's aux subdirectory, resolved on
;; the module load path like the lock above.  See docs/adr/0019.
(define %engram-wrapper
  (local-file (search-path %load-path
                           "interleaved/packages/engram/engram-wrapper.sh")))

(define-public engram
  (package
    (name "engram")
    (version %engram-version)
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/crinklywrappr/engram")
             (commit %engram-commit)))
       (file-name (string-append "engram-" version "-checkout"))
       (sha256
        (base32 "0f0h6kh9zjil3mjd3abflqkv2jd6rrjb12rnxfypd1cyj0vhz5mg"))))
    (build-system gnu-build-system)
    (supported-systems '("x86_64-linux"))
    (inputs
     `(("openjdk" ,openjdk21)
       ("bash-minimal" ,bash-minimal)
       ("glibc" ,glibc)
       ("gcc:lib" ,gcc "lib")
       ("zlib" ,zlib)))
    (native-inputs
     `(("clojure-tools" ,clojure-tools)))
    (arguments
     (list
      #:tests? #f                      ; the build phase runs build.clj ci
      #:modules '((guix build gnu-build-system)
                  (guix build utils)
                  (ice-9 ftw))
      #:phases
      #~(modify-phases %standard-phases
          (delete 'configure)
          ;; build.clj derives the version from git-count-revs, which the
          ;; git-fetch checkout cannot run.  Pin the count to the release tag.
          (add-after 'unpack 'pin-version
            (lambda _
              (substitute* "build.clj"
                (("\\(b/git-count-revs nil\\)")
                 (string-append "\"" #$%engram-commit-count "\"")))))
          (replace 'build
            (lambda* (#:key inputs #:allow-other-keys)
              (let* ((tmp (getenv "TMPDIR"))
                     (m2 (string-append tmp "/m2"))
                     (jdk (assoc-ref inputs "openjdk")))
                ;; Writable copy of the pinned Maven repo: even offline, the
                ;; resolver writes marker files next to artifacts.
                (invoke "cp" "-rL" #$engram-maven-repo m2)
                (for-each (lambda (f) (chmod f #o755))
                          (find-files m2 #:directories? #t))
                (for-each (lambda (f) (chmod f #o644)) (find-files m2))
                ;; The offline resolver rejects a local artifact that lacks a
                ;; _remote.repositories marker naming its repo; synthesize them.
                (for-each
                 (lambda (file)
                   (let ((marker (string-append (dirname file)
                                                "/_remote.repositories")))
                     (call-with-port (open-file marker "a")
                       (lambda (port)
                         (format port "~a>central=~%~a>clojars=~%"
                                 (basename file) (basename file))))))
                 (find-files m2 "\\.(jar|pom)$"))
                ;; Stage the test runner source and point the :test alias at it
                ;; as a local directory.  tools.deps reads a git dependency from a
                ;; git worktree it clones, which the sandbox cannot do.  A local
                ;; directory needs no git and no network.
                (let ((tr (string-append tmp "/test-runner")))
                  (invoke "cp" "-rL" #$test-runner tr)
                  (for-each (lambda (f) (chmod f #o755))
                            (find-files tr #:directories? #t))
                  (for-each (lambda (f) (chmod f #o644)) (find-files tr))
                  (substitute* "deps.edn"
                    (("\\{:git/tag \"v0.5.1\" :git/sha \"dfb30dd\"\\}")
                     (string-append "{:local/root \"" tr "\"}"))))
                ;; Point every basis at the offline repo.  build.clj's
                ;; create-basis reads the project deps.edn, so inject the local
                ;; repo there.  The -Sdeps override covers the tool basis the
                ;; clojure command resolves before build.clj runs.
                (substitute* "deps.edn"
                  (("\\{:paths")
                   (string-append "{:mvn/local-repo \"" m2 "\" :paths")))
                (setenv "HOME" tmp)
                (setenv "JAVA_HOME" jdk)
                (setenv "PATH" (string-append jdk "/bin:" (getenv "PATH")))
                ;; Run the project build: tests, then the uberjar.
                (invoke "clojure"
                        "-Sdeps" (string-append "{:mvn/local-repo \"" m2 "\"}")
                        "-T:build" "ci"))))
          (replace 'install
            (lambda* (#:key inputs #:allow-other-keys)
              (let* ((out #$output)
                     (lib (string-append out "/lib/engram"))
                     (bin (string-append out "/bin"))
                     (bash (search-input-file inputs "/bin/bash"))
                     (java (string-append (assoc-ref inputs "openjdk")
                                          "/bin/java"))
                     (jar (string-append lib "/engram-" #$%engram-version
                                         "-standalone.jar"))
                     ;; The native LMDB library datalevin extracts and loads at
                     ;; runtime needs these.
                     (ldpath (string-join
                              (list (dirname (search-input-file
                                              inputs "/lib/libc.so.6"))
                                    (dirname (search-input-file
                                              inputs "/lib/libgomp.so.1"))
                                    (dirname (search-input-file
                                              inputs "/lib/libz.so.1")))
                              ":"))
                     (wrapper (string-append bin "/engram")))
                (install-file (string-append "target/engram-" #$%engram-version
                                             "-standalone.jar")
                              lib)
                (mkdir-p bin)
                ;; Install the engram wrapper from its own shell file, then patch
                ;; the store paths into it.  The wrapper logic lives in
                ;; engram-wrapper.sh, not here.  See docs/adr/0019.
                (copy-file #$%engram-wrapper wrapper)
                (make-file-writable wrapper)
                (substitute* wrapper
                  (("@BASH@") bash)
                  (("@LDPATH@") ldpath)
                  (("@JAVA@") java)
                  (("@JAR@") jar))
                (chmod wrapper #o555)))))))
    (synopsis "Self-hosted memory server for Claude")
    (description
     "engram is a self-hosted memory server.  It stores atomic facts tagged with
@code{category:label} pairs in a Datalevin database, and serves them over an HTTP
API.  This package builds the server uberjar from source and wraps it to run on
OpenJDK 21.  The @command{engram} command starts the server.")
    (home-page "https://github.com/crinklywrappr/engram")
    (license license:epl2.0)))
